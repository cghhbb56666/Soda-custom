part of 'main.dart';

// Soda 3.0 Premium pages: visualizer, DNA, memories, insights,
// audio lab, smart library and backup. See soda30.dart for the
// data rules; every number here comes from the local library or
// the timed play record, and unknown facts stay 未知.

// --------------------------- visualizer ------------------------------------

class VisualizerPage extends StatefulWidget {
  const VisualizerPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<VisualizerPage> createState() => _VisualizerPageState();
}

class _VisualizerPageState extends State<VisualizerPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ticker;
  List<double> _levels = List.filled(VisualizerMath.bandCount, 0);
  Duration _lastTick = Duration.zero;
  final data = Soda30Data.instance;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  VisualizerEffect get effect => VisualizerEffect.values[
      data.visualizerEffect.clamp(0, VisualizerEffect.values.length - 1)];

  @override
  void initState() {
    super.initState();
    data.load();
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..addListener(_onTick);
    _ticker.repeat();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _onTick() {
    final now = _ticker.lastElapsedDuration ?? Duration.zero;
    var dt = (now - _lastTick).inMicroseconds / 1e6;
    _lastTick = now;
    if (dt <= 0 || dt > 0.1) dt = 1 / 60;
    final reduced =
        data.visualizerReduceMotion || MediaQuery.of(context).disableAnimations;
    final lines = player.lyricLines;
    final index = player.lyricIndex;
    var singing = false;
    var progress = 0.0;
    if (index >= 0 && index < lines.length) {
      final line = lines[index];
      final pos = player.position.inMilliseconds / 1000;
      singing = pos >= line.time && pos <= line.end;
      final span = max(line.end - line.time, 0.1);
      progress = ((pos - line.time) / span).clamp(0.0, 1.0).toDouble();
    }
    final target = reduced
        ? List.filled(VisualizerMath.bandCount, player.playing ? 0.18 : 0.0)
        : VisualizerMath.targetLevels(
            positionSeconds: player.position.inMilliseconds / 1000,
            playing: player.playing,
            lyricProgress: progress,
            singing: singing,
            volume: player.volume,
            speed: player.speed,
            eqGains: store.eqEnabled ? store.eqGains : const [0, 0, 0, 0, 0],
          );
    final next = VisualizerMath.smooth(_levels, target, dt);
    var changed = false;
    for (var i = 0; i < next.length; i++) {
      if ((next[i] - _levels[i]).abs() > 0.001) changed = true;
    }
    _levels = next;
    if (changed && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '律动可视化',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final current = player.current;
          final reduced = data.visualizerReduceMotion ||
              MediaQuery.of(context).disableAnimations;
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () =>
                  player.toggle(),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  player.next(),
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                  player.previous(),
            },
            child: Focus(
              autofocus: true,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final e in VisualizerEffect.values)
                        SodaChip(
                          title: e.label,
                          selected: effect == e,
                          onTap: () {
                            data.visualizerEffect = e.index;
                            data.save();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: SodaLayout.lg),
                  Container(
                    height: 320,
                    decoration: _extraCardDecoration(context, radius: 24),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (effect == VisualizerEffect.halo &&
                            current?.cover != null)
                          Center(
                            child: Cover(
                              url: current!.cover,
                              size: 150 + _levels.first * 26,
                              radius: 24,
                            ),
                          ),
                        CustomPaint(
                          painter: _VisualizerPainter(
                            effect: effect,
                            levels: _levels,
                            accent: context.sodaAccent,
                            accentLight: context.sodaAccentLight,
                            onSurface: Theme.of(context).colorScheme.onSurface,
                            playing: player.playing,
                          ),
                        ),
                        if (current == null)
                          const Center(
                            child: Text('先播放一首歌，这里会跟着律动'),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: SodaLayout.md),
                  if (current != null)
                    Row(
                      children: [
                        Cover(url: current.cover, size: 48),
                        const SizedBox(width: SodaLayout.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(current.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600)),
                              Text(
                                '${current.artist} · ${player.playing ? '播放中' : '已暂停'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 13,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '上一首',
                          icon: const Icon(CupertinoIcons.backward_fill),
                          onPressed: () => player.previous(),
                        ),
                        IconButton(
                          tooltip: player.playing ? '暂停' : '播放',
                          icon: Icon(player.playing
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill),
                          onPressed: () => player.toggle(),
                        ),
                        IconButton(
                          tooltip: '下一首',
                          icon: const Icon(CupertinoIcons.forward_fill),
                          onPressed: () => player.next(),
                        ),
                      ],
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('减弱动效'),
                    subtitle: Text(
                        reduced ? '已按系统或你的设置减弱，画面保持平稳' : '开启后律动变平稳，暂停时完全静止'),
                    value: data.visualizerReduceMotion,
                    onChanged: (v) {
                      data.visualizerReduceMotion = v;
                      data.save();
                    },
                  ),
                  Text(
                    '说明：播放器不提供实时音频波形数据，这里按真实播放进度、歌词演唱时段、音量、速度和你的均衡器增益生成律动预览，不是实时频谱；暂停即静止。键盘：空格暂停，左右方向键切歌。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _VisualizerPainter extends CustomPainter {
  _VisualizerPainter({
    required this.effect,
    required this.levels,
    required this.accent,
    required this.accentLight,
    required this.onSurface,
    required this.playing,
  });
  final VisualizerEffect effect;
  final List<double> levels;
  final Color accent;
  final Color accentLight;
  final Color onSurface;
  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    switch (effect) {
      case VisualizerEffect.bars:
        _bars(canvas, size);
      case VisualizerEffect.wave:
        _wave(canvas, size);
      case VisualizerEffect.ring:
        _ring(canvas, size);
      case VisualizerEffect.particles:
        _particles(canvas, size);
      case VisualizerEffect.halo:
        _halo(canvas, size);
      case VisualizerEffect.minimal:
        _minimal(canvas, size);
    }
  }

  Paint _fill(double alpha) => Paint()
    ..color = Color.lerp(accentLight, accent, 0.5)!.withValues(alpha: alpha);

  void _bars(Canvas canvas, Size size) {
    final count = levels.length;
    final gap = 4.0;
    final barWidth = (size.width - gap * (count + 1)) / count;
    for (var i = 0; i < count; i++) {
      final h = max(4.0, levels[i] * (size.height - 48));
      final x = gap + i * (barWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, size.height - 24 - h, barWidth, h),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(rect, _fill(0.45 + levels[i] * 0.55));
    }
  }

  void _wave(Canvas canvas, Size size) {
    final path = Path();
    final midY = size.height / 2;
    for (var i = 0; i < levels.length; i++) {
      final x = size.width * i / (levels.length - 1);
      final y = midY - (levels[i] - 0.35) * size.height * 0.55;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = accent,
    );
    final mirror = Path();
    for (var i = 0; i < levels.length; i++) {
      final x = size.width * i / (levels.length - 1);
      final y = midY + (levels[i] - 0.35) * size.height * 0.55;
      if (i == 0) {
        mirror.moveTo(x, y);
      } else {
        mirror.lineTo(x, y);
      }
    }
    canvas.drawPath(
      mirror,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = accentLight.withValues(alpha: 0.55),
    );
  }

  void _ring(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final base = min(size.width, size.height) * 0.26;
    for (var i = 0; i < levels.length; i++) {
      final angle = i / levels.length * 2 * pi - pi / 2;
      final inner = base;
      final outer = base + 12 + levels[i] * base * 0.85;
      canvas.drawLine(
        centre + Offset(cos(angle) * inner, sin(angle) * inner),
        centre + Offset(cos(angle) * outer, sin(angle) * outer),
        Paint()
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..color = accent.withValues(alpha: 0.4 + levels[i] * 0.6),
      );
    }
    canvas.drawCircle(
      centre,
      base * 0.72,
      Paint()..color = accent.withValues(alpha: 0.12),
    );
  }

  void _particles(Canvas canvas, Size size) {
    for (var i = 0; i < levels.length * 3; i++) {
      final band = i % levels.length;
      final level = levels[band];
      final seed = soda30Hash('particle-$i');
      final x = (seed % 1000) / 1000 * size.width;
      final baseY = ((seed ~/ 1000) % 1000) / 1000 * size.height;
      final y = baseY - level * 46;
      final radius = 1.6 + level * 4.2;
      canvas.drawCircle(
        Offset(x, y.clamp(6, size.height - 6).toDouble()),
        radius,
        _fill(0.25 + level * 0.65),
      );
    }
  }

  void _halo(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final level =
        levels.isEmpty ? 0.0 : levels.reduce((a, b) => a + b) / levels.length;
    for (var ring = 3; ring >= 1; ring--) {
      canvas.drawCircle(
        centre,
        92 + ring * 26 + level * 34,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = accent.withValues(alpha: 0.10 + level * 0.16 / ring),
      );
    }
    canvas.drawCircle(
      centre,
      96 + level * 30,
      Paint()..color = accent.withValues(alpha: 0.08 + level * 0.10),
    );
  }

  void _minimal(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final count = 9;
    final gap = size.width / (count + 1);
    for (var i = 0; i < count; i++) {
      final level = levels[(i * levels.length / count).floor()];
      final h = 6 + level * size.height * 0.42;
      final x = gap * (i + 1);
      canvas.drawLine(
        Offset(x, midY - h / 2),
        Offset(x, midY + h / 2),
        Paint()
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = onSurface.withValues(alpha: 0.35 + level * 0.55),
      );
    }
  }

  @override
  bool shouldRepaint(_VisualizerPainter old) =>
      old.effect != effect ||
      old.levels != levels ||
      old.accent != accent ||
      old.playing != playing;
}

// -------------------------------- DNA --------------------------------------

class DnaPage extends StatelessWidget {
  const DnaPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    final data = Soda30Data.instance;
    return _extraScaffold(
      context,
      title: '音乐 DNA',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, data]),
        builder: (context, _) {
          final dna = DnaProfile.compute(store, data);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              if (!dna.hasData)
                const SodaEmptyState(
                  title: '画像还没长出来',
                  icon: CupertinoIcons.chart_pie_fill,
                  message: '播放几首歌后，这里会按真实记录生成你的听歌画像。',
                )
              else ...[
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: _extraCardDecoration(context, radius: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${dna.totalPlays} 次播放',
                        style: const TextStyle(
                            fontSize: 30, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '听过 ${dna.distinctSongs} 首歌 · ${dna.distinctArtists} 位歌手',
                        style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 14),
                      for (final trait in dna.traits)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(CupertinoIcons.sparkles,
                                  size: 15, color: context.sodaAccent),
                              const SizedBox(width: 8),
                              Expanded(child: Text(trait)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: SodaLayout.xl),
                const SectionHeader(title: '歌手占比', subtitle: '按播放次数'),
                const SizedBox(height: SodaLayout.md),
                for (final entry in dna.topArtists) ...[
                  Row(
                    children: [
                      Expanded(child: Text(entry.key)),
                      Text('${entry.value} 次'),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _extraBar(
                    context,
                    fraction:
                        dna.totalPlays == 0 ? 0 : entry.value / dna.totalPlays,
                    height: 8,
                  ),
                  const SizedBox(height: SodaLayout.md),
                ],
                const SectionHeader(title: '听歌习惯'),
                const SizedBox(height: SodaLayout.md),
                _soda30StatRow(
                    context, '重复播放占比', '${(dna.repeatRate * 100).round()}%'),
                _soda30StatRow(context, '只听一次的新歌占比',
                    '${(dna.exploreRate * 100).round()}%'),
                _soda30StatRow(
                    context, '喜欢的歌占听过歌曲', '${(dna.likedRatio * 100).round()}%'),
                _soda30StatRow(
                    context,
                    '平均单曲时长',
                    dna.avgMinutes > 0
                        ? '${dna.avgMinutes.toStringAsFixed(1)} 分钟'
                        : '未知'),
                _soda30StatRow(context, '最常听歌时段',
                    dna.activeHour >= 0 ? '${dna.activeHour} 点左右' : '记录积累中'),
                const SizedBox(height: SodaLayout.md),
                Text(
                  '口径：占比按本机播放次数计算；时段只用带时间的播放记录，旧记录没有时间，不估算。歌曲年代没有可靠数据，不展示。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

Widget _soda30StatRow(BuildContext context, String label, String value) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

// ------------------------------ memories -----------------------------------

class MemoriesPage extends StatelessWidget {
  const MemoriesPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    final data = Soda30Data.instance;
    return _extraScaffold(
      context,
      title: '回忆',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final shelves = MemoriesEngine.shelves(store, data, DateTime.now());
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              soda30Note(
                  context, '带时间的播放记录从 Soda 3.0 开始积累；更早的播放只有次数、没有日期，不会编造回忆时间。点一个回忆看详情，可以分享，也可以删掉它的记录。'),
              if (shelves.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 24),
                  child: SodaEmptyState(
                    title: '回忆还在积累',
                    icon: CupertinoIcons.clock_fill,
                    message: '多听几天歌，这里会出现最近一周、往年今日和久未播放。',
                  ),
                ),
              for (final shelf in shelves) ...[
                const SizedBox(height: SodaLayout.xl),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MemoryDetailPage(
                            store: store, player: player, shelf: shelf),
                      ),
                    ),
                    child: SectionHeader(
                      title: shelf.title,
                      subtitle: '${shelf.detail} · 点开看详情',
                      trailing: const Icon(CupertinoIcons.chevron_right,
                          size: 15),
                    ),
                  ),
                ),
                const SizedBox(height: SodaLayout.sm),
                soda30SongRows(context,
                    songs: shelf.songs,
                    store: store,
                    player: player,
                    source: 'memories'),
              ],
              const SizedBox(height: SodaLayout.xxl),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeader(
                        title: '隐私', subtitle: '回忆只存在这台设备上，不上传'),
                    const SizedBox(height: SodaLayout.sm),
                    Text(
                      '带时间记录共 ${data.events.length} 条，只用于回忆、报告和推荐，保存在本机。清除后回忆和趋势会重新积累；我喜欢、歌单和播放次数不受影响。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: SodaLayout.md),
                    OutlinedButton.icon(
                      onPressed: data.events.isEmpty
                          ? null
                          : () async {
                              final confirmed = await _extraConfirm(
                                context,
                                '清除全部带时间记录？',
                                '回忆、往年今日和趋势统计会被清掉，重新积累。我喜欢、歌单和播放次数保留。',
                                '清除',
                              );
                              if (!confirmed || !context.mounted) return;
                              final removed = data.clearTimedRecords();
                              toast(context, '已清除 $removed 条记录');
                            },
                      icon: const Icon(CupertinoIcons.trash, size: 16),
                      label: const Text('清除带时间记录'),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One memory shelf in full: play it, share it as text, or
/// delete the timed records behind it (privacy).
class MemoryDetailPage extends StatelessWidget {
  const MemoryDetailPage(
      {super.key,
      required this.store,
      required this.player,
      required this.shelf});
  final Store store;
  final PlayerCtl player;
  final MemoryShelf shelf;

  String get _shareText {
    final buffer = StringBuffer()
      ..writeln('我的 Soda 回忆 · ${shelf.title}')
      ..writeln(shelf.detail);
    for (var i = 0; i < shelf.songs.length; i++) {
      buffer.writeln(
          '${i + 1}. 《${shelf.songs[i].name}》— ${shelf.songs[i].artist}');
    }
    return buffer.toString().trim();
  }

  @override
  Widget build(BuildContext context) {
    final data = Soda30Data.instance;
    return _extraScaffold(
      context,
      title: shelf.title,
      actions: [
        IconButton(
          icon: const Icon(CupertinoIcons.share),
          tooltip: '分享这个回忆',
          onPressed: () async {
            try {
              await Share.share(_shareText, subject: '我的 Soda 回忆');
            } catch (_) {
              await Clipboard.setData(ClipboardData(text: _shareText));
              if (context.mounted) toast(context, '已复制到剪贴板');
            }
          },
        ),
      ],
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: SectionHeader(
                  title: shelf.title,
                  subtitle: '${shelf.detail} · ${shelf.songs.length} 首'),
            ),
            const SizedBox(height: SodaLayout.md),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: PlayShuffleActions(
                  songs: shelf.songs, player: player, source: 'memories'),
            ),
            const SizedBox(height: SodaLayout.md),
            soda30SongRows(context,
                songs: shelf.songs,
                store: store,
                player: player,
                source: 'memories'),
            const SizedBox(height: SodaLayout.xl),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '删除这个回忆只会清掉这些歌的带时间记录，我喜欢、歌单和播放次数都保留。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: SodaLayout.md),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final confirmed = await _extraConfirm(
                        context,
                        '删除「${shelf.title}」的记录？',
                        '这些歌的带时间播放记录会被清掉，这个回忆就不再出现。',
                        '删除记录',
                      );
                      if (!confirmed || !context.mounted) return;
                      final removed = data.deleteTimedRecordsFor(
                          shelf.songs.map((s) => s.id).toSet());
                      toast(context, '已删除 $removed 条记录');
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(CupertinoIcons.trash, size: 16),
                    label: const Text('删除这个回忆的记录'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------ insights -----------------------------------

class InsightPage extends StatelessWidget {
  const InsightPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    final data = Soda30Data.instance;
    return _extraScaffold(
      context,
      title: '听歌洞察',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final report = InsightEngine.compute(store, data, DateTime.now());
          const bucketLabels = ['凌晨', '上午', '下午', '晚上'];
          const weekdayLabels = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
          final maxBucket = report.hourBuckets.fold<int>(0, max);
          final maxWeekday = report.weekdayCounts.fold<int>(0, max);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              const SectionHeader(title: '最近趋势', subtitle: '带时间的播放记录'),
              const SizedBox(height: SodaLayout.md),
              if (report.timedPlays == 0)
                const Text('带时间的记录还在积累，先听几天歌再来看趋势。')
              else ...[
                _soda30StatRow(context, '最近 7 天', '${report.last7} 次'),
                _soda30StatRow(context, '再往前 7 天', '${report.prev7} 次'),
                _soda30StatRow(
                  context,
                  '变化',
                  report.trendRatio == null
                      ? '上一周期没有记录，无法比较'
                      : '${report.trendRatio! >= 0 ? '+' : ''}${(report.trendRatio! * 100).round()}%',
                ),
              ],
              const SizedBox(height: SodaLayout.xl),
              const SectionHeader(title: '听歌时段'),
              const SizedBox(height: SodaLayout.md),
              for (var i = 0; i < 4; i++) ...[
                Row(children: [
                  SizedBox(width: 44, child: Text(bucketLabels[i])),
                  Expanded(
                    child: _extraBar(
                      context,
                      fraction: maxBucket == 0
                          ? 0
                          : report.hourBuckets[i] / maxBucket,
                      height: 10,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('${report.hourBuckets[i]} 次'),
                ]),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: SodaLayout.lg),
              const SectionHeader(title: '星期分布'),
              const SizedBox(height: SodaLayout.md),
              for (var i = 0; i < 7; i++) ...[
                Row(children: [
                  SizedBox(width: 44, child: Text(weekdayLabels[i])),
                  Expanded(
                    child: _extraBar(
                      context,
                      fraction: maxWeekday == 0
                          ? 0
                          : report.weekdayCounts[i] / maxWeekday,
                      height: 10,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('${report.weekdayCounts[i]} 次'),
                ]),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: SodaLayout.lg),
              const SectionHeader(title: '歌曲排行', subtitle: '按累计播放次数'),
              const SizedBox(height: SodaLayout.sm),
              if (report.topSongs.isEmpty)
                const Text('还没有播放记录。')
              else
                for (var i = 0; i < report.topSongs.length; i++)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: _extraRankBadge(context, i),
                    title: Text(report.topSongs[i].key.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(report.topSongs[i].key.artist,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text('${report.topSongs[i].value} 次'),
                    onTap: () => player.playQueue(
                        report.topSongs.map((e) => e.key).toList(), i),
                  ),
              const SizedBox(height: SodaLayout.lg),
              const SectionHeader(title: '歌手排行'),
              const SizedBox(height: SodaLayout.sm),
              for (var i = 0; i < report.topArtists.length; i++)
                _soda30StatRow(context, '${i + 1}. ${report.topArtists[i].key}',
                    '${report.topArtists[i].value} 次'),
              const SizedBox(height: SodaLayout.lg),
              const SectionHeader(title: '专辑排行'),
              const SizedBox(height: SodaLayout.sm),
              if (report.topAlbums.isEmpty)
                const Text('播放记录里还没有专辑信息。')
              else
                for (var i = 0; i < report.topAlbums.length; i++)
                  _soda30StatRow(
                      context,
                      '${i + 1}. 《${report.topAlbums[i].key}》',
                      '${report.topAlbums[i].value} 次'),
              const SizedBox(height: SodaLayout.md),
              Text(
                '口径：趋势、时段和星期只统计带时间的播放记录（共 ${report.timedPlays} 条）；排行按累计播放次数。歌曲年代没有可靠数据，标为未知，不估算。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ----------------------------- audio lab -----------------------------------

class AudioLabPage extends StatefulWidget {
  const AudioLabPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<AudioLabPage> createState() => _AudioLabPageState();
}

class _AudioLabPageState extends State<AudioLabPage> {
  final data = Soda30Data.instance;
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    data.load();
  }

  String _formatText(Song song) {
    final path = song.localPath;
    if (path != null && path.isNotEmpty) {
      final dot = path.lastIndexOf('.');
      if (dot >= 0 && dot < path.length - 1) {
        return path.substring(dot + 1).toUpperCase();
      }
    }
    return '未知';
  }

  String _bitrateText(Song song) {
    final path = song.localPath;
    if (path == null || song.durationMS <= 0) return '未知';
    try {
      final file = File(path);
      if (!file.existsSync()) return '未知';
      final kbps = file.lengthSync() * 8 / (song.durationMS / 1000) / 1000;
      return '约 ${kbps.round()} kbps（按文件大小估算）';
    } catch (_) {
      return '未知';
    }
  }

  String _fileSizeText(Song song) {
    final path = song.localPath;
    if (path == null) return '未知';
    try {
      final file = File(path);
      if (!file.existsSync()) return '未知';
      return _extraFormatBytes(file.lengthSync());
    } catch (_) {
      return '未知';
    }
  }

  Future<void> _savePreset() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('保存均衡器预设'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '预设名'),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    sodaDisposeLater(controller);
    if (name == null || name.isEmpty) return;
    data.customEqPresets.removeWhere((p) => p.name == name);
    data.customEqPresets.add(CustomEqPreset(name, List.of(store.eqGains)));
    data.save();
    if (mounted) toast(context, '已保存预设「$name」');
  }

  void _applyPreset(CustomEqPreset preset) {
    store.eqPreset = preset.name;
    store.eqGains = List.of(preset.gains);
    store.eqEnabled = true;
    store.save();
    player.applyEq();
    toast(context, '已应用预设「${preset.name}」');
  }

  Future<void> _exportPreset(CustomEqPreset preset) async {
    final text = EqPresetCodec.encode(preset);
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出均衡器预设',
      fileName: 'soda-eq-${preset.name}.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: Uint8List.fromList(utf8.encode(text)),
    );
    if (path == null) {
      await Share.share(text, subject: 'Soda 均衡器预设 ${preset.name}');
    } else if (mounted) {
      toast(context, '预设已导出');
    }
  }

  Future<void> _importPreset() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final preset = EqPresetCodec.decode(await File(path).readAsString());
      if (preset == null) {
        if (mounted) toast(context, '这个文件不是均衡器预设');
        return;
      }
      data.customEqPresets.removeWhere((p) => p.name == preset.name);
      data.customEqPresets.add(preset);
      data.save();
      if (mounted) toast(context, '已导入预设「${preset.name}」');
    } catch (_) {
      if (mounted) toast(context, '预设导入失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '音频实验室',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final song = player.current;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              const SectionHeader(title: '当前音频信息'),
              const SizedBox(height: SodaLayout.md),
              if (song == null)
                const Text('先播放一首歌，这里会显示它的音频信息。')
              else ...[
                _soda30StatRow(context, '歌曲', song.name),
                _soda30StatRow(context, '歌手', song.artist),
                _soda30StatRow(
                    context, '专辑', song.album.isEmpty ? '未知' : song.album),
                _soda30StatRow(context, '时长',
                    song.durationMS > 0 ? song.durationText : '未知'),
                _soda30StatRow(context, '播放线路', song.line.label),
                _soda30StatRow(context, '当前音质', player.activeQuality.label),
                _soda30StatRow(context, '格式', _formatText(song)),
                _soda30StatRow(context, '码率', _bitrateText(song)),
                _soda30StatRow(context, '采样率', '未知'),
                _soda30StatRow(context, '位深', '未知'),
                _soda30StatRow(context, '本地文件大小', _fileSizeText(song)),
                _soda30StatRow(
                    context, '播放速度', '${player.speed.toStringAsFixed(2)}x'),
                _soda30StatRow(
                    context, '音量', '${(player.volume * 100).round()}%'),
                Text(
                  '拿不到的音频参数如实标未知，不估算冒充；本地文件码率按文件大小与时长估算并已注明。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: SodaLayout.xl),
              const SectionHeader(title: '均衡器预设', subtitle: '保存当前五段增益，随时切换'),
              const SizedBox(height: SodaLayout.md),
              _soda30StatRow(context, '当前预设', store.eqPreset),
              _soda30StatRow(context, '五段增益',
                  store.eqGains.map((g) => g.toStringAsFixed(0)).join(' / ')),
              _soda30StatRow(
                  context,
                  '均衡器',
                  !sodaEqSupported
                      ? 'Windows 上不可用'
                      : store.eqEnabled
                          ? '已开启'
                          : '已关闭'),
              if (!sodaEqSupported)
                Text(
                  'Windows 上均衡器不可用，预设和增益只保存、不生效；安卓上即时生效。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: SodaLayout.md),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SodaChip(
                    title: '保存当前为预设',
                    icon: CupertinoIcons.plus,
                    selected: true,
                    onTap: _savePreset,
                  ),
                  SodaChip(
                    title: '导入预设',
                    icon: CupertinoIcons.arrow_down_circle,
                    onTap: _importPreset,
                  ),
                  SodaChip(
                    title: '打开音效页',
                    icon: CupertinoIcons.slider_horizontal_3,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => EqPage(store: store, player: player)),
                    ),
                  ),
                ],
              ),
              if (data.customEqPresets.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('还没有自定义预设，在音效页调好增益后回来保存。'),
                ),
              for (final preset in data.customEqPresets)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(preset.name),
                  subtitle: Text(preset.gains
                      .map((g) => g.toStringAsFixed(0))
                      .join(' / ')),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: sodaEqSupported ? '应用' : 'Windows 上不可用',
                        icon: const Icon(CupertinoIcons.play_fill, size: 18),
                        onPressed:
                            sodaEqSupported ? () => _applyPreset(preset) : null,
                      ),
                      IconButton(
                        tooltip: '导出',
                        icon: const Icon(CupertinoIcons.share, size: 18),
                        onPressed: () => _exportPreset(preset),
                      ),
                      IconButton(
                        tooltip: '删除',
                        icon: const Icon(CupertinoIcons.trash, size: 18),
                        onPressed: () {
                          data.customEqPresets.remove(preset);
                          data.save();
                        },
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: SodaLayout.xl),
              const SectionHeader(title: '诊断'),
              const SizedBox(height: SodaLayout.md),
              _soda30StatRow(context, '线路配置版本', store.lineConfigVersion),
              _soda30StatRow(context, '队列长度', '${player.queue.length} 首'),
              _soda30StatRow(context, '缓冲状态', player.buffering ? '缓冲中' : '正常'),
              _soda30StatRow(
                  context, '智能音频引擎', store.smartAudio ? '已开启' : '已关闭'),
              _soda30StatRow(
                  context, '音量均衡', store.loudnessNormalize ? '已开启' : '已关闭'),
              if (player.error != null)
                _soda30StatRow(context, '最近播放提示', player.error!),
              if (store.diagnostics.isEmpty)
                const Text('暂无诊断记录。')
              else
                for (final line in store.diagnostics.take(8))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(line,
                        style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant)),
                  ),
            ],
          );
        },
      ),
    );
  }
}

// --------------------------- smart library ---------------------------------

enum _LibraryView { songs, artists, albums, duplicates, missing, smart }

extension on _LibraryView {
  String get label => switch (this) {
        _LibraryView.songs => '全部歌曲',
        _LibraryView.artists => '歌手',
        _LibraryView.albums => '专辑',
        _LibraryView.duplicates => '重复歌曲',
        _LibraryView.missing => '缺封面',
        _LibraryView.smart => '智能歌单',
      };
}

class SmartLibraryPage extends StatefulWidget {
  const SmartLibraryPage(
      {super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<SmartLibraryPage> createState() => _SmartLibraryPageState();
}

class _SmartLibraryPageState extends State<SmartLibraryPage> {
  _LibraryView view = _LibraryView.songs;
  LibrarySort sort = LibrarySort.recent;
  String query = '';
  bool likedOnly = false;
  bool downloadedOnly = false;
  bool selecting = false;
  final Set<String> selectedIds = {};

  // Batch download progress.
  bool _batchRunning = false;
  bool _batchCancel = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  final data = Soda30Data.instance;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    data.load();
  }

  List<Song> get _all => soda30LibrarySongs(store);

  List<Song> get _visible => SmartLibraryEngine.filterSort(
        _all,
        store: store,
        query: query,
        sort: sort,
        likedOnly: likedOnly,
        downloadedOnly: downloadedOnly,
        missingCoverOnly: view == _LibraryView.missing,
      );

  void _batchLike() {
    var added = 0;
    for (final song in _all.where((s) => selectedIds.contains(s.id))) {
      if (!store.isLiked(song)) {
        // Through toggleLiked so each like lands in the
        // unified event log like a single tap does.
        store.toggleLiked(song);
        added++;
      }
    }
    toast(context, '已加入我喜欢 $added 首');
    setState(() {
      selecting = false;
      selectedIds.clear();
    });
  }

  Future<void> _batchAddToPlaylist() async {
    if (store.playlists.isEmpty) {
      toast(context, '先在资料库新建一个歌单');
      return;
    }
    final target = await showModalBottomSheet<Playlist>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('加入歌单')),
            for (final playlist in store.playlists)
              ListTile(
                title: Text(playlist.name),
                subtitle: Text('${playlist.songs.length} 首'),
                onTap: () => Navigator.pop(context, playlist),
              ),
          ],
        ),
      ),
    );
    if (target == null) return;
    var added = 0;
    for (final song in _all.where((s) => selectedIds.contains(s.id))) {
      if (!target.songs.any((s) => s.id == song.id)) {
        target.songs.add(song);
        added++;
      }
    }
    if (added > 0) {
      Soda30Data.instance.recordEvent(SodaEventType.playlistUpdated, null,
          source: 'batch-add:${target.name}:$added');
    }
    store.save();
    if (mounted) toast(context, '已加入「${target.name}」$added 首');
    setState(() {
      selecting = false;
      selectedIds.clear();
    });
  }

  Future<void> _batchDownload() async {
    if (_batchRunning) return;
    final songs = _all.where((s) => selectedIds.contains(s.id)).toList();
    if (songs.isEmpty) return;
    setState(() {
      _batchRunning = true;
      _batchCancel = false;
      _batchDone = 0;
      _batchTotal = songs.length;
    });
    var done = 0;
    var failed = 0;
    for (final song in songs) {
      if (_batchCancel) break;
      try {
        final path = await player.downloadSong(song);
        if (path != null) {
          done++;
        } else {
          failed++;
        }
      } catch (_) {
        failed++;
      }
      if (mounted) setState(() => _batchDone = done + failed);
    }
    final cancelled = _batchCancel;
    if (mounted) {
      setState(() {
        _batchRunning = false;
        selecting = false;
        selectedIds.clear();
      });
      toast(
        context,
        cancelled
            ? '已取消批量下载，已下载 $done 首'
            : failed == 0
                ? '已下载 $done / ${songs.length} 首'
                : '已下载 $done 首，$failed 首失败',
      );
    }
  }

  Future<void> _createRule([SmartRule? existing]) async {
    final nameController = TextEditingController(text: existing?.name ?? '');
    final artistController =
        TextEditingController(text: existing?.artistContains ?? '');
    var minPlays = existing?.minPlays ?? 0;
    var liked = existing?.likedOnly ?? false;
    var downloaded = existing?.downloadedOnly ?? false;
    var missing = existing?.missingCoverOnly ?? false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(existing == null ? '新建智能歌单' : '编辑智能歌单'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: '歌单名'),
                ),
                TextField(
                  controller: artistController,
                  decoration: const InputDecoration(hintText: '歌手包含（可空）'),
                ),
                Row(
                  children: [
                    const Text('播放不少于'),
                    Expanded(
                      child: Slider(
                        value: minPlays.toDouble(),
                        min: 0,
                        max: 20,
                        divisions: 20,
                        label: '$minPlays 次',
                        onChanged: (v) => setLocal(() => minPlays = v.round()),
                      ),
                    ),
                    Text('$minPlays 次'),
                  ],
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('只看我喜欢'),
                  value: liked,
                  onChanged: (v) => setLocal(() => liked = v ?? false),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('只看已下载'),
                  value: downloaded,
                  onChanged: (v) => setLocal(() => downloaded = v ?? false),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('只看缺封面'),
                  value: missing,
                  onChanged: (v) => setLocal(() => missing = v ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(existing == null ? '创建' : '保存')),
          ],
        ),
      ),
    );
    final name = nameController.text.trim();
    final artist = artistController.text.trim();
    nameController.dispose();
    artistController.dispose();
    if (ok != true || name.isEmpty) return;
    if (existing != null) data.smartRules.remove(existing);
    data.smartRules.removeWhere((r) => r.name == name);
    data.smartRules.add(SmartRule(
      name: name,
      artistContains: artist,
      minPlays: minPlays,
      likedOnly: liked,
      downloadedOnly: downloaded,
      missingCoverOnly: missing,
    ));
    data.save();
  }

  Widget _groupList(Map<String, List<Song>> groups) {
    final entries = groups.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    if (entries.isEmpty) {
      return const SodaEmptyState(
        title: '这里还没有歌',
        icon: CupertinoIcons.music_note_list,
        message: '播放或收藏几首歌后，这里会自动整理。',
      );
    }
    return Column(
      children: [
        for (final entry in entries)
          ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
            leading: Cover(
                url: entry.value.first.cover, size: SodaLayout.trackArtwork),
            title:
                Text(entry.key, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${entry.value.length} 首'),
            trailing: const Icon(CupertinoIcons.chevron_right, size: 14),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SongListPage(
                  title: entry.key,
                  songs: entry.value,
                  store: store,
                  player: player,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _songList(List<Song> songs) {
    if (songs.isEmpty) {
      return const SodaEmptyState(
        title: '没有符合条件的歌',
        icon: CupertinoIcons.music_note,
        message: '换个筛选条件试试。',
      );
    }
    if (!selecting) {
      return soda30SongRows(context,
          songs: songs, store: store, player: player);
    }
    return Column(
      children: [
        for (final song in songs)
          CheckboxListTile(
            value: selectedIds.contains(song.id),
            onChanged: (v) => setState(() {
              if (v == true) {
                selectedIds.add(song.id);
              } else {
                selectedIds.remove(song.id);
              }
            }),
            secondary: Cover(url: song.cover, size: 44),
            title:
                Text(song.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle:
                Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '智能资料库',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final duplicates = SmartLibraryEngine.duplicates(_all);
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: '筛选歌名、歌手或专辑',
                    prefixIcon: Icon(CupertinoIcons.search, size: 18),
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final v in _LibraryView.values)
                      SodaChip(
                        title: v == _LibraryView.duplicates &&
                                duplicates.isNotEmpty
                            ? '${v.label} ${duplicates.length}'
                            : v.label,
                        selected: view == v,
                        onTap: () => setState(() => view = v),
                      ),
                  ],
                ),
              ),
              if (view == _LibraryView.songs ||
                  view == _LibraryView.missing) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in LibrarySort.values)
                        SodaChip(
                          title: s.label,
                          selected: sort == s,
                          onTap: () => setState(() => sort = s),
                        ),
                      SodaChip(
                        title: '只看我喜欢',
                        selected: likedOnly,
                        onTap: () => setState(() => likedOnly = !likedOnly),
                      ),
                      SodaChip(
                        title: '只看已下载',
                        selected: downloadedOnly,
                        onTap: () =>
                            setState(() => downloadedOnly = !downloadedOnly),
                      ),
                      SodaChip(
                        title: selecting ? '取消选择' : '批量选择',
                        icon: CupertinoIcons.checkmark_circle,
                        selected: selecting,
                        onTap: () => setState(() {
                          selecting = !selecting;
                          selectedIds.clear();
                        }),
                      ),
                    ],
                  ),
                ),
                if (selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SodaChip(
                          title: '已选 ${selectedIds.length} 首 · 加入我喜欢',
                          icon: CupertinoIcons.heart_fill,
                          selected: selectedIds.isNotEmpty,
                          onTap: selectedIds.isEmpty || _batchRunning
                              ? null
                              : _batchLike,
                        ),
                        SodaChip(
                          title: '加入歌单',
                          icon: CupertinoIcons.music_note_list,
                          onTap: selectedIds.isEmpty || _batchRunning
                              ? null
                              : _batchAddToPlaylist,
                        ),
                        SodaChip(
                          title: _batchRunning
                              ? '下载中 $_batchDone/$_batchTotal'
                              : '批量下载',
                          icon: CupertinoIcons.arrow_down_circle_fill,
                          selected: _batchRunning,
                          onTap: selectedIds.isEmpty || _batchRunning
                              ? null
                              : _batchDownload,
                        ),
                        if (_batchRunning)
                          SodaChip(
                            title: '取消下载',
                            icon: CupertinoIcons.xmark_circle,
                            onTap: () => setState(() => _batchCancel = true),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: SodaLayout.md),
                _songList(_visible),
              ] else if (view == _LibraryView.artists) ...[
                const SizedBox(height: SodaLayout.md),
                _groupList(SmartLibraryEngine.groupByArtist(_all)),
              ] else if (view == _LibraryView.albums) ...[
                const SizedBox(height: SodaLayout.md),
                _groupList(SmartLibraryEngine.groupByAlbum(_all)),
              ] else if (view == _LibraryView.duplicates) ...[
                soda30Note(context, '同名同歌手在资料库里出现多次时列在这里，只提示、不自动删除，保留哪一首由你决定。'),
                const SizedBox(height: SodaLayout.md),
                if (duplicates.isEmpty)
                  const SodaEmptyState(
                    title: '没有重复歌曲',
                    icon: CupertinoIcons.checkmark_circle_fill,
                    message: '资料库很干净。',
                  )
                else
                  for (final group in duplicates) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: SodaLayout.inset),
                      child: SectionHeader(
                        title: group.first.name,
                        subtitle: '${group.first.artist} · ${group.length} 份',
                      ),
                    ),
                    soda30SongRows(context,
                        songs: group, store: store, player: player),
                    const SizedBox(height: SodaLayout.md),
                  ],
              ] else if (view == _LibraryView.smart) ...[
                soda30Note(context, '智能歌单按规则实时生成，资料库变了它就跟着变，不是冻结的副本。'),
                const SizedBox(height: SodaLayout.md),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                  child: _extraPrimaryButton(
                    context,
                    label: '新建智能歌单',
                    icon: CupertinoIcons.plus,
                    onPressed: _createRule,
                  ),
                ),
                const SizedBox(height: SodaLayout.md),
                if (data.smartRules.isEmpty)
                  const SodaEmptyState(
                    title: '还没有智能歌单',
                    icon: CupertinoIcons.sparkles,
                    message: '比如「常听的歌」：播放不少于 5 次。',
                  ),
                for (final rule in data.smartRules)
                  Builder(builder: (context) {
                    final songs = SmartLibraryEngine.evaluateRule(rule, store);
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: SodaLayout.inset),
                      leading: Cover(
                          url: songs.isEmpty ? null : songs.first.cover,
                          size: SodaLayout.trackArtwork),
                      title: Text(rule.name),
                      subtitle: Text('${rule.summary} · ${songs.length} 首'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '播放',
                            icon:
                                const Icon(CupertinoIcons.play_fill, size: 18),
                            onPressed: songs.isEmpty
                                ? null
                                : () => player.playQueue(songs, 0),
                          ),
                          IconButton(
                            tooltip: '编辑规则',
                            icon: const Icon(CupertinoIcons.pencil, size: 18),
                            onPressed: () => _createRule(rule),
                          ),
                          IconButton(
                            tooltip: '删除规则',
                            icon: const Icon(CupertinoIcons.trash, size: 18),
                            onPressed: () {
                              data.smartRules.remove(rule);
                              data.save();
                            },
                          ),
                        ],
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SongListPage(
                            title: rule.name,
                            songs: songs,
                            store: store,
                            player: player,
                          ),
                        ),
                      ),
                    );
                  }),
              ],
            ],
          );
        },
      ),
    );
  }
}

// ------------------------------- backup ------------------------------------

class BackupPage extends StatefulWidget {
  const BackupPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final data = Soda30Data.instance;
  String? _pendingText;
  BackupPreview? _preview;
  Store get store => widget.store;

  @override
  void initState() {
    super.initState();
    data.load();
  }

  Future<void> _export() async {
    final text = Backup30.exportJson(store, data);
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出完整备份',
      fileName: 'soda-backup.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: Uint8List.fromList(utf8.encode(text)),
    );
    store.markBackupExported();
    if (path == null) {
      await Share.share(text, subject: 'Soda 完整备份');
    } else if (mounted) {
      toast(context, '备份已导出，含校验码');
    }
  }

  Future<void> _pick() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final text = await File(path).readAsString();
      setState(() {
        _pendingText = text;
        _preview = Backup30.preview(text, store);
      });
    } catch (_) {
      if (mounted) toast(context, '这个文件读不了，换一个备份文件试试');
    }
  }

  Future<void> _merge() async {
    final text = _pendingText;
    final preview = _preview;
    if (text == null || preview == null || !preview.ok) return;
    final confirmed = await _extraConfirm(
      context,
      '合并导入这份备份？',
      '将新增喜欢 ${preview.newLiked} 首、新歌单 ${preview.newPlaylists} 个；原有数据不会被覆盖或删除。',
      '合并导入',
    );
    if (!confirmed || !mounted) return;
    try {
      final summary = Backup30.merge(text, store, data);
      setState(() {
        _pendingText = null;
        _preview = null;
      });
      toast(context, summary);
    } catch (_) {
      toast(context, '导入失败，原有数据未改动');
    }
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '备份增强',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, data]),
        builder: (context, _) {
          final preview = _preview;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              const SectionHeader(
                  title: '完整备份', subtitle: '含喜欢、歌单、播放记录与 3.0 数据，带校验码'),
              const SizedBox(height: SodaLayout.md),
              _soda30StatRow(context, '我喜欢', '${store.liked.length} 首'),
              _soda30StatRow(context, '我的歌单', '${store.playlists.length} 个'),
              _soda30StatRow(context, '播放记录', '${store.playedSongs.length} 首'),
              _soda30StatRow(context, '带时间记录', '${data.events.length} 条'),
              _soda30StatRow(context, '不喜欢记录',
                  '${data.dislikedIds.length} 首歌、${data.dislikedArtists.length} 位歌手'),
              const SizedBox(height: SodaLayout.md),
              _extraPrimaryButton(
                context,
                label: '导出完整备份',
                icon: CupertinoIcons.share,
                onPressed: _export,
              ),
              const SizedBox(height: SodaLayout.xl),
              const SectionHeader(title: '恢复备份', subtitle: '先校验和预览，确认后才合并'),
              const SizedBox(height: SodaLayout.md),
              OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(CupertinoIcons.folder, size: 17),
                label: const Text('选择备份文件'),
              ),
              if (preview != null) ...[
                const SizedBox(height: SodaLayout.lg),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: _extraCardDecoration(context),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        preview.ok ? '校验通过，可以合并' : '这份备份有问题',
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      _soda30StatRow(context, '备份版本', 'v${preview.version}'),
                      if (preview.exportedAt.isNotEmpty)
                        _soda30StatRow(context, '导出时间', preview.exportedAt),
                      _soda30StatRow(
                          context,
                          '校验码',
                          switch (preview.checksumOk) {
                            true => '通过',
                            false => '未通过',
                            null => '旧版备份，无校验码',
                          }),
                      _soda30StatRow(context, '我喜欢',
                          '${preview.liked} 首（新增 ${preview.newLiked} 首）'),
                      _soda30StatRow(context, '最近播放', '${preview.recent} 首'),
                      _soda30StatRow(context, '歌单',
                          '${preview.playlists} 个 · ${preview.playlistSongs} 首（新增 ${preview.newPlaylists} 个）'),
                      for (final problem in preview.problems)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(problem,
                              style: TextStyle(color: context.sodaAccent)),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: SodaLayout.md),
                _extraPrimaryButton(
                  context,
                  label: '合并导入',
                  icon: CupertinoIcons.arrow_down_circle_fill,
                  onPressed: preview.ok ? _merge : null,
                ),
                const SizedBox(height: 8),
                Text(
                  '合并只补充缺失的数据、保留更高的播放次数，永远不覆盖或删除你现有的数据。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

// ------------------------------ Soda Now -----------------------------------

/// One glance at right now: what is playing, what is next,
/// what today actually sounded like (from the timed event
/// log), the artists heard most, and the last mood picked.
/// Nothing here is estimated; an empty record says so.
class SodaNowPage extends StatefulWidget {
  const SodaNowPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<SodaNowPage> createState() => _SodaNowPageState();
}

class _SodaNowPageState extends State<SodaNowPage> {
  final data = Soda30Data.instance;
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    data.load();
  }

  Song? get _next {
    if (player.queue.isEmpty || player.shuffle) return null;
    if (player.index + 1 < player.queue.length) {
      return player.queue[player.index + 1];
    }
    if (player.repeat == RepeatMode.all && player.queue.length > 1) {
      return player.queue.first;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: 'Soda Now',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final now = DateTime.now();
          bool isToday(PlayEvent e) =>
              e.at.year == now.year &&
              e.at.month == now.month &&
              e.at.day == now.day;
          final todayPlays = data.playEvents.where(isToday).toList();
          final todayCompleted = data.events
              .where(
                  (e) => e.type == SodaEventType.trackCompleted && isToday(e))
              .length;
          final todaySkipped = data.events
              .where((e) => e.type == SodaEventType.trackSkipped && isToday(e))
              .length;
          final byId = <String, Song>{
            for (final song in soda30LibrarySongs(store)) song.id: song,
            ...store.playedSongs,
          };
          final todaySongs = soda30Dedupe([
            for (final e in todayPlays.reversed)
              if (byId[e.songId] case final song?) song,
          ]).take(5).toList();
          final topArtists = soda30Ranked(soda30ArtistPlays(store), take: 5);
          final lastMood = data.events
              .where((e) => e.type == SodaEventType.moodSelected)
              .lastOrNull;
          final profile = MusicProfile.compute(store, data);
          final current = player.current;
          final next = _next;
          void open(Widget page) => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => page));
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: _extraCardDecoration(context, radius: 24),
                child: current == null
                    ? const SodaEmptyState(
                        title: '现在没在播放',
                        icon: CupertinoIcons.play_circle,
                        message: '播一首歌，这里会显示正在播放和下一首。',
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Cover(url: current.cover, size: 72),
                              const SizedBox(width: SodaLayout.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      player.playing ? '正在播放' : '已暂停',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: context.sodaAccent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(current.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w700)),
                                    Text(current.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 13,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant)),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: player.playing ? '暂停' : '播放',
                                icon: Icon(
                                    player.playing
                                        ? CupertinoIcons.pause_fill
                                        : CupertinoIcons.play_fill,
                                    size: 26),
                                onPressed: () => player.toggle(),
                              ),
                              IconButton(
                                tooltip: '下一首',
                                icon: const Icon(CupertinoIcons.forward_fill,
                                    size: 22),
                                onPressed: () => player.next(),
                              ),
                            ],
                          ),
                          const SizedBox(height: SodaLayout.md),
                          Text(
                            player.shuffle
                                ? '下一首：随机播放中，播到才知道'
                                : next == null
                                    ? '下一首：队列到头了'
                                    : '下一首：《${next.name}》— ${next.artist}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: SodaLayout.xl),
              const SectionHeader(title: '今日播放', subtitle: '按带时间的记录统计'),
              const SizedBox(height: SodaLayout.sm),
              _soda30StatRow(context, '今天开始播放', '${todayPlays.length} 次'),
              _soda30StatRow(context, '完整听完', '$todayCompleted 首'),
              _soda30StatRow(context, '手动跳过', '$todaySkipped 首'),
              _soda30StatRow(
                  context,
                  '当前心情',
                  lastMood?.source == null
                      ? '还没选过'
                      : '${lastMood!.source}（${lastMood.at.month}月${lastMood.at.day}日选的）'),
              if (profile.insufficientData)
                soda30Note(context, '听歌记录还不多，画像先不下结论；多听几首，推荐会越来越准。'),
              if (todaySongs.isNotEmpty) ...[
                const SizedBox(height: SodaLayout.md),
                soda30SongRows(context,
                    songs: todaySongs, store: store, player: player),
              ],
              if (topArtists.isNotEmpty) ...[
                const SizedBox(height: SodaLayout.xl),
                const SectionHeader(title: '常听歌手', subtitle: '按播放次数'),
                const SizedBox(height: SodaLayout.md),
                for (final entry in topArtists)
                  _soda30StatRow(context, entry.key, '${entry.value} 次'),
              ],
              const SizedBox(height: SodaLayout.xl),
              const SectionHeader(title: '快捷入口'),
              const SizedBox(height: SodaLayout.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: QuickAction(
                      title: '电台',
                      detail: '连续听，不用选歌',
                      icon: CupertinoIcons.dot_radiowaves_left_right,
                      onTap: () =>
                          open(RadioPage(store: store, player: player)),
                    ),
                  ),
                  const SizedBox(width: SodaLayout.md),
                  Expanded(
                    child: QuickAction(
                      title: '封面流',
                      detail: '关注歌手、收藏专辑、歌单与最近',
                      icon: CupertinoIcons.square_stack_3d_up_fill,
                      onTap: () => open(CoverFlowPage(
                          store: store,
                          player: player,
                          initialMode: CoverFlowMode.library)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: SodaLayout.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: QuickAction(
                      title: '音乐 DNA',
                      detail: '你的听歌画像',
                      icon: CupertinoIcons.chart_pie_fill,
                      onTap: () => open(DnaPage(store: store, player: player)),
                    ),
                  ),
                  const SizedBox(width: SodaLayout.md),
                  Expanded(
                    child: QuickAction(
                      title: '心情',
                      detail: '八种心情一键开听',
                      icon: CupertinoIcons.heart_circle_fill,
                      onTap: () => open(MoodPage(store: store, player: player)),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
