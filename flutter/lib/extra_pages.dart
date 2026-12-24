part of 'main.dart';

// --------------------------- extra pages -----------------------------------
// 听歌报告 / 已下载与本地 / 音效 / 车载模式 / 反馈与诊断 / 存储空间 /
// 帮助与隐私 / 首次引导。文案不出现任何平台名。

Widget _extraScaffold(
  BuildContext context, {
  required String title,
  required Widget child,
  List<Widget>? actions,
  bool showBack = true,
}) {
  return Scaffold(
    extendBodyBehindAppBar: true,
    appBar: AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      // UI 3.0: glass back capsule, same chrome as the player.
      leading: showBack
          ? Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Glass(
                radius: 999,
                child: SodaRoundIconButton(
                  icon: CupertinoIcons.chevron_left,
                  size: 19,
                  semanticLabel: '返回',
                  onTap: () => Navigator.pop(context),
                ),
              ),
            )
          : null,
      leadingWidth: showBack ? 68 : null,
      // No top bar title anywhere: only the floating
      // icons. The page name lives in its content header;
      // `title` stays as the page's semantic label.
      title: Semantics(label: title, child: const SizedBox.shrink()),
      actions: actions,
    ),
    body: SodaBackground(
      child: SafeArea(child: child),
    ),
  );
}

Widget _extraSection(
  BuildContext context,
  String title,
  List<Widget> children,
) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        SodaSurface(child: Column(children: children)),
      ],
    ),
  );
}

Widget _extraEmpty(String text, {IconData icon = CupertinoIcons.music_note}) {
  return Builder(
    builder: (context) => Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(icon, size: 22, color: context.sodaAccent),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              height: 1.45,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Primary capsule button: gradient fill, 54 high, semibold 17 label,
/// white rim and accent shadow (report share / detail actions on iOS).
Widget _extraPrimaryButton(
  BuildContext context, {
  required String label,
  IconData? icon,
  required VoidCallback? onPressed,
  double height = 54,
}) {
  final enabled = onPressed != null;
  return Opacity(
    opacity: enabled ? 1 : 0.45,
    child: Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            context.sodaAccentLight,
            context.sodaAccent,
            context.sodaAccentDeep
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.28),
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: context.sodaAccent.withValues(alpha: 0.3),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onPressed,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: Colors.white),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Section header: title2 (22) bold, footnote (13) subtitle, gap 2.
Widget _extraSectionHeader(
  BuildContext context,
  String title, {
  String? subtitle,
}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
      ),
      if (subtitle != null) ...[
        const SizedBox(height: 2),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ],
  );
}

/// Flat report card: primary at 4.5%, hairline stroke, radius 22.
BoxDecoration _extraCardDecoration(BuildContext context, {double radius = 22}) {
  final onSurface = Theme.of(context).colorScheme.onSurface;
  return BoxDecoration(
    color: onSurface.withValues(alpha: 0.045),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: onSurface.withValues(alpha: 0.07), width: 0.5),
  );
}

/// Rank badge: 28 circle, orange / grey / brown for the top three.
Widget _extraRankBadge(BuildContext context, int index) {
  final scheme = Theme.of(context).colorScheme;
  final color = switch (index) {
    0 => Colors.orange,
    1 => Colors.grey,
    2 => Colors.brown,
    _ => scheme.onSurface.withValues(alpha: 0.07),
  };
  return Container(
    width: 28,
    height: 28,
    alignment: Alignment.center,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    child: Text(
      '${index + 1}',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: index < 3 ? Colors.white : scheme.onSurfaceVariant,
      ),
    ),
  );
}

/// Capsule progress bar with the accent gradient fill.
Widget _extraBar(
  BuildContext context, {
  required double fraction,
  required double height,
  double minFill = 10,
}) {
  return LayoutBuilder(
    builder: (context, constraints) => Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.07),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          width: max(
            minFill,
            constraints.maxWidth * fraction.clamp(0.0, 1.0).toDouble(),
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: LinearGradient(
              colors: [
                context.sodaAccentLight,
                context.sodaAccent,
                context.sodaAccentDeep
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<bool> _extraConfirm(
  BuildContext context,
  String title,
  String body,
  String ok,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: context.sodaAccent),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return result ?? false;
}

String _extraFormatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

String _extraDurationText(Duration d) {
  final s = max(d.inSeconds, 0);
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

Future<Directory> _extraDownloadsDir() async {
  final dir = await getApplicationDocumentsDirectory();
  return Directory('${dir.path}/Downloads');
}

Future<int> _extraDirBytes(Directory dir) async {
  var total = 0;
  try {
    if (!await dir.exists()) return 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {
          // 单个文件读不到就跳过，不影响总占用统计。
        }
      }
    }
  } catch (_) {
    // 目录不存在或无权限时按 0 处理。
  }
  return total;
}

// ------------------------------ 听歌报告 ------------------------------------
// Follows the iOS report: large title, 210 hero card (blurred top cover
// under the accent gradient, 64pt total), capsule share button, 2x2 stat
// grid, then ranked artist / song cards with gradient bars. Page inset
// 20, section gap 28, bottom padding 110.

enum ReportPeriod { day, week, month, year, all }

extension ReportPeriodName on ReportPeriod {
  String get label => switch (this) {
        ReportPeriod.day => '今日',
        ReportPeriod.week => '本周',
        ReportPeriod.month => '本月',
        ReportPeriod.year => '今年',
        ReportPeriod.all => '累计',
      };
}

class ReportPeriodStats {
  const ReportPeriodStats({
    required this.plays,
    required this.distinctSongs,
    required this.distinctArtists,
    required this.completed,
    required this.skipped,
    required this.topSongs,
    required this.topArtists,
  });
  final int plays;
  final int distinctSongs;
  final int distinctArtists;
  final int completed;
  final int skipped;
  final List<MapEntry<Song, int>> topSongs;
  final List<MapEntry<String, int>> topArtists;
}

/// Period stats from the timed event log only: a play counts
/// in the day/week/month/year it actually started. Songs the
/// library no longer knows still count toward plays, but never
/// appear in rankings with an invented name.
ReportPeriodStats reportPeriodStats({
  required List<PlayEvent> events,
  required Map<String, Song> playedSongs,
  required ReportPeriod period,
  required DateTime now,
}) {
  bool inPeriod(DateTime at) {
    if (at.isAfter(now)) return false;
    return switch (period) {
      ReportPeriod.day =>
        at.year == now.year && at.month == now.month && at.day == now.day,
      ReportPeriod.week =>
        now.difference(DateTime(at.year, at.month, at.day)).inDays <
            now.weekday,
      ReportPeriod.month => at.year == now.year && at.month == now.month,
      ReportPeriod.year => at.year == now.year,
      ReportPeriod.all => true,
    };
  }

  var plays = 0;
  var completed = 0;
  var skipped = 0;
  final songCounts = <String, int>{};
  final artistCounts = <String, int>{};
  final artists = <String>{};
  for (final event in events) {
    if (!inPeriod(event.at)) continue;
    switch (event.type) {
      case SodaEventType.trackStarted:
        plays++;
        songCounts[event.songId] = (songCounts[event.songId] ?? 0) + 1;
        final song = playedSongs[event.songId];
        if (song != null) {
          for (final artist in Api.splitArtists(song.artist)) {
            final name = artist.trim();
            if (name.isEmpty) continue;
            artists.add(name);
            artistCounts[name] = (artistCounts[name] ?? 0) + 1;
          }
        }
      case SodaEventType.trackCompleted:
        completed++;
      case SodaEventType.trackSkipped:
        skipped++;
    }
  }
  final topSongs = <MapEntry<Song, int>>[
    for (final entry in songCounts.entries)
      if (playedSongs[entry.key] case final song?)
        MapEntry(song, entry.value),
  ]..sort((a, b) => b.value.compareTo(a.value));
  final topArtists = artistCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return ReportPeriodStats(
    plays: plays,
    distinctSongs: songCounts.length,
    distinctArtists: artists.length,
    completed: completed,
    skipped: skipped,
    topSongs: topSongs.take(10).toList(),
    topArtists: topArtists.take(10).toList(),
  );
}

class ReportPage extends StatefulWidget {
  const ReportPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  ReportPeriod _period = ReportPeriod.all;
  final GlobalKey _cardKey = GlobalKey();
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  List<MapEntry<Song, int>> get _allTopSongs {
    final entries = <MapEntry<Song, int>>[];
    for (final entry in store.playCounts.entries) {
      final song = store.playedSongs[entry.key];
      if (song != null && entry.value > 0) {
        entries.add(MapEntry(song, entry.value));
      }
    }
    entries.sort((a, b) => b.value.compareTo(a.value));
    return entries.take(10).toList();
  }

  List<MapEntry<String, int>> get _allTopArtists {
    final counts = <String, int>{};
    for (final entry in store.playCounts.entries) {
      final song = store.playedSongs[entry.key];
      if (song == null || entry.value <= 0) continue;
      final artist = song.artist.trim().isEmpty ? '未知歌手' : song.artist.trim();
      counts[artist] = (counts[artist] ?? 0) + entry.value;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(10).toList();
  }

  int get _allPlays =>
      store.playCounts.values.fold<int>(0, (sum, n) => sum + n);

  ReportPeriodStats get _stats => reportPeriodStats(
        events: Soda30Data.instance.events,
        playedSongs: store.playedSongs,
        period: _period,
        now: DateTime.now(),
      );

  bool get _isAll => _period == ReportPeriod.all;
  int get _totalPlays => _isAll ? _allPlays : _stats.plays;
  List<MapEntry<Song, int>> get _topSongs =>
      _isAll ? _allTopSongs : _stats.topSongs;
  List<MapEntry<String, int>> get _topArtists =>
      _isAll ? _allTopArtists : _stats.topArtists;

  int get _distinctArtists =>
      _isAll ? _topArtistsAll.length : _stats.distinctArtists;

  Set<String> get _topArtistsAll {
    final artists = <String>{};
    for (final entry in store.playCounts.entries) {
      final song = store.playedSongs[entry.key];
      if (song != null && entry.value > 0) artists.add(song.artist);
    }
    return artists;
  }

  String get _todayText {
    const weekdays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    final now = DateTime.now();
    return '${now.month}月${now.day}日 ${weekdays[now.weekday - 1]}';
  }

  String _reportText() {
    final buffer = StringBuffer()
      ..writeln('我的 Soda 听歌报告 · ${_period.label}')
      ..writeln('${_period.label}播放：$_totalPlays 次')
      ..writeln(
          '听过歌曲：${_isAll ? store.playedSongs.length : _stats.distinctSongs} 首')
      ..writeln('我喜欢的音乐：${store.liked.length} 首');
    final songs = _topSongs;
    if (songs.isNotEmpty) {
      buffer.writeln('最常听的歌：');
      for (var i = 0; i < songs.length && i < 5; i++) {
        buffer.writeln(
          '${i + 1}. 《${songs[i].key.name}》— ${songs[i].key.artist}'
          '（${songs[i].value} 次）',
        );
      }
    }
    final artists = _topArtists;
    if (artists.isNotEmpty) {
      buffer.writeln('最常听的歌手：');
      for (var i = 0; i < artists.length && i < 5; i++) {
        buffer.writeln('${i + 1}. ${artists[i].key}（${artists[i].value} 次）');
      }
    }
    return buffer.toString().trim();
  }

  Future<void> _share(BuildContext context) async {
    try {
      await Share.share(_reportText(), subject: '我的 Soda 听歌报告');
    } catch (_) {
      if (context.mounted) toast(context, '分享失败，请重试');
    }
  }

  /// Renders the share card below to a real PNG (3x).
  Future<Uint8List?> _capturePng() async {
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ImageByteFormat.png);
      image.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveImage(BuildContext context) async {
    final bytes = await _capturePng();
    if (bytes == null) {
      if (context.mounted) toast(context, '图片生成失败，请重试');
      return;
    }
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '保存报告图片',
      fileName: 'soda-report-${_period.name}.png',
      type: FileType.custom,
      allowedExtensions: ['png'],
      bytes: bytes,
    );
    if (path != null && context.mounted) toast(context, '报告图片已保存');
  }

  Future<void> _shareImage(BuildContext context) async {
    final bytes = await _capturePng();
    if (bytes == null) {
      if (context.mounted) toast(context, '图片生成失败，请重试');
      return;
    }
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/soda-report-${_period.name}.png');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles([XFile(file.path, mimeType: 'image/png')],
          subject: '我的 Soda 听歌报告');
    } catch (_) {
      if (context.mounted) toast(context, '分享失败，请重试');
    }
  }

  /// The card that becomes the share image: real numbers for
  /// the chosen period, nothing else.
  Widget _shareCard(BuildContext context) {
    final songs = _topSongs.take(3).toList();
    final artists = _topArtists.take(3).toList();
    return RepaintBoundary(
      key: _cardKey,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              context.sodaAccentLight,
              context.sodaAccent,
              context.sodaAccentDeep,
            ],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Soda 听歌报告 · ${_period.label}',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('$_totalPlays',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 48,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(width: 6),
                Text('${_period.label}播放',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
              ],
            ),
            Text(
              '听过 ${_isAll ? store.playedSongs.length : _stats.distinctSongs} 首歌 · '
              '$_distinctArtists 位歌手 · 我喜欢 ${store.liked.length} 首',
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9), fontSize: 13),
            ),
            if (!_isAll)
              Text('完整听完 ${_stats.completed} 首 · 跳过 ${_stats.skipped} 首',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 13)),
            if (songs.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('最常听的歌',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
              for (var i = 0; i < songs.length; i++)
                Text(
                    '${i + 1}. 《${songs[i].key.name}》— ${songs[i].key.artist}（${songs[i].value} 次）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
            if (artists.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('最常听的歌手',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
              for (var i = 0; i < artists.length; i++)
                Text('${i + 1}. ${artists[i].key}（${artists[i].value} 次）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13)),
            ],
            const SizedBox(height: 14),
            Text('数据只保存在本机',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.75),
                    fontSize: 11)),
          ],
        ),
      ),
    );
  }

  Widget _hero(BuildContext context) {
    final topCover = _topSongs.isEmpty ? null : _topSongs.first.key.cover;
    return Container(
      height: 210,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: context.sodaAccent.withValues(alpha: 0.35),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (topCover != null && topCover.isNotEmpty)
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
                child: Image.network(
                  sodaCoverUrl(topCover)!,
                  fit: BoxFit.cover,
                  cacheWidth: 1080,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    context.sodaAccentLight.withValues(alpha: 0.72),
                    context.sodaAccent.withValues(alpha: 0.72),
                    context.sodaAccentDeep.withValues(alpha: 0.72),
                  ],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.05),
                    Colors.black.withValues(alpha: 0.45),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Row(
                    children: [
                      Icon(
                        CupertinoIcons.chart_bar_fill,
                        size: 12,
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _todayText,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '$_totalPlays',
                        style: const TextStyle(
                          fontSize: 64,
                          fontWeight: FontWeight.w700,
                          height: 1.05,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '首${_period.label}播放',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _totalPlays == 0
                        ? (_isAll
                            ? '播几首歌，这里就会有你的听歌报告'
                            : '${_period.label}还没有播放记录，带时间记录从现在开始积累')
                        : '听过 ${_isAll ? store.playedSongs.length : _stats.distinctSongs} 首歌 · '
                            '$_distinctArtists 位歌手',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      color: Colors.white.withValues(alpha: 0.88),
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

  Widget _statCard(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required int value,
    required String unit,
    required String label,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _extraCardDecoration(context, radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(11),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.35),
                  blurRadius: 8,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Icon(icon, size: 20, color: Colors.white),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 4),
              Text(
                unit,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _artistsSection(
    BuildContext context,
    List<MapEntry<String, int>> topArtists,
    List<MapEntry<Song, int>> topSongs,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final maxCount = topArtists.isEmpty ? 1 : topArtists.first.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _extraSectionHeader(context, '最常听歌手', subtitle: '按播放次数'),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _extraCardDecoration(context),
          child: Column(
            children: [
              for (var i = 0; i < topArtists.length; i++) ...[
                if (i > 0) const SizedBox(height: 18),
                InkWell(
                  onTap: () {
                    final songs = [
                      for (final entry in topSongs)
                        if ((entry.key.artist.trim().isEmpty
                                ? '未知歌手'
                                : entry.key.artist.trim()) ==
                            topArtists[i].key)
                          entry.key,
                    ];
                    if (songs.isNotEmpty) player.playQueue(songs, 0);
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _extraRankBadge(context, i),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              topArtists[i].key,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          Text(
                            '${topArtists[i].value} 次',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.only(left: 40),
                        child: _extraBar(
                          context,
                          fraction: topArtists[i].value / max(maxCount, 1),
                          height: 8,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _songsSection(
    BuildContext context,
    List<MapEntry<Song, int>> topSongs,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final maxCount = topSongs.isEmpty ? 1 : topSongs.first.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _extraSectionHeader(context, '最常听歌曲', subtitle: '点一首直接播放'),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: _extraCardDecoration(context),
          child: Column(
            children: [
              for (var i = 0; i < topSongs.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 92),
                    child: Divider(
                      height: 0.5,
                      thickness: 0.5,
                      color: scheme.onSurface.withValues(alpha: 0.08),
                    ),
                  ),
                InkWell(
                  onTap: () => player.playQueue(
                    [for (final entry in topSongs) entry.key],
                    i,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        _extraRankBadge(context, i),
                        const SizedBox(width: 12),
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.18),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Cover(url: topSongs[i].key.cover),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                topSongs[i].key.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.2,
                                  color:
                                      player.current?.id == topSongs[i].key.id
                                          ? context.sodaAccent
                                          : scheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                topSongs[i].key.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 5),
                              _extraBar(
                                context,
                                fraction: topSongs[i].value / max(maxCount, 1),
                                height: 5,
                                minFill: 8,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (player.current?.id == topSongs[i].key.id) ...[
                              Icon(
                                CupertinoIcons.waveform,
                                size: 12,
                                color: context.sodaAccent,
                              ),
                              const SizedBox(height: 3),
                            ],
                            Text(
                              '${topSongs[i].value} 次',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _emptyCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
      decoration: _extraCardDecoration(context),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  context.sodaAccentLight,
                  context.sodaAccent,
                  context.sodaAccentDeep
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: context.sodaAccent.withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Icon(
              CupertinoIcons.music_note,
              size: 28,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            '还没有听歌记录',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Text(
            '去搜索一首喜欢的歌，报告会自动生成',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player, Soda30Data.instance]),
      builder: (context, _) {
        final topSongs = _topSongs;
        final topArtists = _topArtists;
        return _extraScaffold(
          context,
          title: '听歌报告',
          actions: [
            IconButton(
              icon: const Icon(CupertinoIcons.share),
              tooltip: '分享报告',
              onPressed: () => _share(context),
            ),
          ],
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
            children: [
              const Text(
                '听歌报告',
                style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final period in ReportPeriod.values)
                  SodaChip(
                    title: period.label,
                    selected: _period == period,
                    onTap: () => setState(() => _period = period),
                  ),
              ]),
              if (!_isAll) ...[
                const SizedBox(height: 10),
                Text(
                  '日 / 周 / 月 / 年按带时间的播放记录统计；更早的播放只有累计次数，不会倒推日期。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              _hero(context),
              const SizedBox(height: 20),
              _shareCard(context),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: [
                SodaChip(
                  title: '保存图片',
                  icon: CupertinoIcons.arrow_down_circle,
                  selected: true,
                  onTap: () => _saveImage(context),
                ),
                SodaChip(
                  title: '分享图片',
                  icon: CupertinoIcons.photo,
                  selected: true,
                  onTap: () => _shareImage(context),
                ),
                SodaChip(
                  title: '分享文字',
                  icon: CupertinoIcons.text_bubble,
                  onTap: () => _share(context),
                ),
              ]),
              const SizedBox(height: 28),
              _extraPrimaryButton(
                context,
                label: '分享报告图片',
                icon: CupertinoIcons.share,
                onPressed: () => _shareImage(context),
              ),
              const SizedBox(height: 28),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _statCard(
                      context,
                      icon: CupertinoIcons.play_circle_fill,
                      color: context.sodaAccent,
                      value:
                          _isAll ? store.playedSongs.length : _stats.distinctSongs,
                      unit: '首',
                      label: '${_period.label}听过歌曲',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _statCard(
                      context,
                      icon: CupertinoIcons.heart_fill,
                      color: Colors.pink,
                      value: store.liked.length,
                      unit: '首',
                      label: '我喜欢的音乐',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _statCard(
                      context,
                      icon: CupertinoIcons.arrow_down_circle_fill,
                      color: Colors.blue,
                      value: store.downloads.length,
                      unit: '首',
                      label: '已下载 / 本地',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _statCard(
                      context,
                      icon: CupertinoIcons.music_note_list,
                      color: Colors.orange,
                      value: store.playlists.length,
                      unit: '个',
                      label: '我的歌单',
                    ),
                  ),
                ],
              ),
              if (topArtists.isNotEmpty) ...[
                const SizedBox(height: 28),
                _artistsSection(context, topArtists, topSongs),
              ],
              if (topSongs.isNotEmpty) ...[
                const SizedBox(height: 28),
                _songsSection(context, topSongs),
              ],
              if (_totalPlays == 0) ...[
                const SizedBox(height: 28),
                _emptyCard(context),
              ],
              const SizedBox(height: 32),
              Text(
                '数据只保存在本机',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.35),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------- 已下载 / 本地 ---------------------------------

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  int? _bytes;
  bool _importing = false;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    _refreshSize();
  }

  Future<void> _refreshSize() async {
    final bytes = await _extraDirBytes(await _extraDownloadsDir());
    if (mounted) setState(() => _bytes = bytes);
  }

  String _songSizeText(Song song) {
    final path = song.localPath;
    if (path == null) return '';
    final file = File(path);
    if (!file.existsSync()) return '文件缺失';
    return _extraFormatBytes(file.lengthSync());
  }

  Future<void> _delete(Song song) async {
    final ok = await _extraConfirm(
      context,
      '删除这首歌？',
      '《${song.name}》会从已下载里移除，本地文件也会一起删掉。',
      '删除',
    );
    if (!ok || !mounted) return;
    if (player.current?.id == song.id && player.playing) {
      await player.pauseByUser();
    }
    final done = await store.deleteDownload(song);
    await _refreshSize();
    if (mounted) {
      toast(context, done && store.saveError == null ? '已删除' : '删除失败，文件可能正在使用');
    }
  }

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: true,
      );
      if (result == null) return;
      final folder = await _extraDownloadsDir();
      await folder.create(recursive: true);
      final added = <Song>[];
      for (final picked in result.files) {
        final path = picked.path;
        if (path == null) continue;
        final source = File(path);
        if (!await source.exists() || await source.length() == 0) continue;
        final size = await source.length();
        final duplicate = store.downloads.any((s) =>
            s.line == Line.local &&
            s.localPath != null &&
            s.localPath!.split(RegExp(r'[/\\]')).last == picked.name &&
            File(s.localPath!).existsSync() &&
            File(s.localPath!).lengthSync() == size);
        if (duplicate) continue;
        final dot = picked.name.lastIndexOf('.');
        final base = dot > 0 ? picked.name.substring(0, dot) : picked.name;
        final ext = dot > 0 ? picked.name.substring(dot) : '';
        var dest = File('${folder.path}/${picked.name}');
        var suffix = 1;
        while (await dest.exists()) {
          suffix++;
          dest = File('${folder.path}/$base ($suffix)$ext');
        }
        try {
          await source.copy(dest.path);
        } catch (_) {
          continue;
        }
        var title = base.trim();
        var artist = '本地导入';
        final parts = title.split(' - ');
        if (parts.length >= 2 && parts.first.trim().isNotEmpty) {
          artist = parts.first.trim();
          title = parts.sublist(1).join(' - ').trim();
        }
        if (title.isEmpty) title = '本地歌曲';
        added.add(
          Song(
            name: title,
            artist: artist,
            line: Line.local,
            handle: dest.path,
            localPath: dest.path,
          ),
        );
      }
      if (added.isEmpty) {
        if (mounted) toast(context, '没有导入成功');
        return;
      }
      for (final song in added) {
        store.downloads.removeWhere((s) => s.id == song.id);
      }
      store.downloads.insertAll(0, added);
      await store.save();
      await _refreshSize();
      if (mounted) toast(context, '已导入 ${added.length} 首本地音频');
    } catch (_) {
      store.logDiagnostic('导入本地音频失败');
      if (mounted) toast(context, '导入失败，请重试');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _play(int index) {
    final song = store.downloads[index];
    final path = song.localPath;
    if (song.line == Line.local && (path == null || !File(path).existsSync())) {
      toast(context, '文件已不存在');
      return;
    }
    player.playQueue(List.of(store.downloads), index);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final downloads = store.downloads;
        return _extraScaffold(
          context,
          title: '已下载 / 本地',
          child: ListView(
            children: [
              _extraSection(context, '离线', [
                SwitchListTile(
                  secondary: Icon(
                    CupertinoIcons.arrow_down_circle_fill,
                    color: context.sodaAccent,
                  ),
                  title: const Text('离线模式'),
                  subtitle: const Text('开启后只播放已下载和本地歌曲'),
                  activeThumbColor: context.sodaAccentMuted,
                  value: store.offline,
                  onChanged: (value) {
                    store.offline = value;
                    store.save();
                  },
                ),
                ListTile(
                  leading: Icon(
                    CupertinoIcons.folder_fill,
                    color: context.sodaAccent,
                  ),
                  title: Text('已下载 ${downloads.length} 首'),
                  subtitle: Text(
                    _bytes == null
                        ? '存储占用计算中…'
                        : '存储占用 ${_extraFormatBytes(_bytes!)}',
                  ),
                ),
              ]),
              if (player.downloadProgress >= 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: Glass(
                    radius: 18,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '正在下载… ${(player.downloadProgress * 100).round()}%',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: player.downloadProgress.clamp(0.0, 1.0),
                            minHeight: 6,
                            color: context.sodaAccent,
                            backgroundColor:
                                context.sodaAccent.withValues(alpha: 0.16),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: _extraPrimaryButton(
                  context,
                  label: _importing ? '正在导入…' : '导入本地音频',
                  icon: CupertinoIcons.folder_fill,
                  onPressed: _importing ? null : _import,
                ),
              ),
              if (downloads.isEmpty)
                _extraEmpty(
                  '还没有已下载的歌曲。\n播放时点下载，或导入本机音频到这里。',
                  icon: CupertinoIcons.arrow_down_circle_fill,
                )
              else
                _extraSection(context, '歌曲', [
                  for (var i = 0; i < downloads.length; i++)
                    SongRow(
                      song: downloads[i],
                      playing: player.current?.id == downloads[i].id,
                      equalizerPlaying: player.playing,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _songSizeText(downloads[i]),
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(CupertinoIcons.trash, size: 20),
                            tooltip: '删除',
                            onPressed: () => _delete(downloads[i]),
                          ),
                        ],
                      ),
                      onTap: () => _play(i),
                    ),
                ]),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// --------------------------------- 音效 -------------------------------------

const _extraEqPresets = <String, List<double>>{
  '原声': [0, 0, 0, 0, 0],
  '低音增强': [7, 5, 2, 0, 1],
  '人声': [-2, -1, 3, 4, 2],
  '明亮': [0, 0, 2, 4, 6],
  '流行': [4, 2, -1, 2, 4],
  '古典': [5, 3, -1, 2, 4],
  '摇滚': [6, 3, -1, 2, 5],
  '爵士': [4, 2, 1, 2, 3],
  '电子': [6, 4, 0, 3, 5],
};

const _extraEqBandLabels = ['60 Hz', '230 Hz', '910 Hz', '3.6 kHz', '14 kHz'];

class EqPage extends StatefulWidget {
  const EqPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<EqPage> createState() => _EqPageState();
}

class _EqPageState extends State<EqPage> {
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  /// Windows has no equalizer effect in the player: the whole
  /// page is shown disabled there instead of pretending the
  /// switch does something. Android keeps the real effect.
  bool get _supported => sodaEqSupported;
  bool get _enabled => _supported && store.eqEnabled;

  void _applyPreset(String name, List<double> gains) {
    setState(() {
      store.eqPreset = name;
      store.eqGains = List.of(gains);
    });
    store.save();
    player.applyEq();
  }

  String _gainText(double gain) {
    if (gain == 0) return '0 dB';
    final sign = gain > 0 ? '+' : '';
    return '$sign${gain.toStringAsFixed(1)} dB';
  }

  /// Capsule chip: gradient + white label when selected, card fill with
  /// a hairline stroke otherwise, 44 minimum height.
  Widget _presetChip(BuildContext context, String name, List<double> gains) {
    final scheme = Theme.of(context).colorScheme;
    final selected = store.eqPreset == name;
    return Opacity(
      opacity: _enabled ? 1 : 0.45,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    context.sodaAccentLight,
                    context.sodaAccent,
                    context.sodaAccentDeep
                  ],
                )
              : null,
          color: selected ? null : scheme.surface.withValues(alpha: 0.9),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : scheme.onSurface.withValues(alpha: 0.12),
            width: 0.5,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: _enabled ? () => _applyPreset(name, gains) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                widthFactor: 1,
                child: Text(
                  name,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: selected ? Colors.white : scheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '音效',
      child: ListView(
        children: [
          _extraSection(context, '均衡器', [
            SwitchListTile(
              secondary:
                  Icon(CupertinoIcons.waveform, color: context.sodaAccent),
              title: const Text('均衡器'),
              subtitle: Text(_supported
                  ? '当前预设：${store.eqPreset}'
                  : 'Windows 上不可用，播放器没有均衡器效果'),
              activeThumbColor: context.sodaAccentMuted,
              value: _supported && store.eqEnabled,
              onChanged: _supported
                  ? (value) {
                      setState(() => store.eqEnabled = value);
                      store.save();
                      player.applyEq();
                    }
                  : null,
            ),
            if (!_supported)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Text(
                  '这里的开关、预设和增益在 Windows 上都不会生效，'
                  '所以直接禁用，不假装可用。已保存的增益保留，'
                  '在安卓上打开会按保存的值生效。',
                  style: TextStyle(fontSize: 13, height: 1.5),
                ),
              ),
          ]),
          _extraSection(context, '预设', [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _extraEqPresets.entries)
                    _presetChip(context, entry.key, entry.value),
                ],
              ),
            ),
          ]),
          _extraSection(context, '五段增益', [
            for (var i = 0; i < 5; i++)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(
                        _extraEqBandLabels[i],
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: store.eqGains[i].clamp(-12.0, 12.0).toDouble(),
                        min: -12,
                        max: 12,
                        divisions: 48,
                        activeColor: context.sodaAccent,
                        inactiveColor:
                            context.sodaAccent.withValues(alpha: 0.20),
                        label: _gainText(store.eqGains[i]),
                        onChanged: _enabled
                            ? (value) => setState(() {
                                  store.eqGains[i] = value;
                                  store.eqPreset = '自定义';
                                })
                            : null,
                        onChangeEnd: _enabled
                            ? (_) {
                                store.save();
                                player.applyEq();
                              }
                            : null,
                      ),
                    ),
                    SizedBox(
                      width: 64,
                      child: Text(
                        _gainText(store.eqGains[i]),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 13,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: _enabled
                        ? () => _applyPreset('原声', _extraEqPresets['原声']!)
                        : null,
                    icon: const Icon(CupertinoIcons.arrow_counterclockwise),
                    label: const Text('恢复原声'),
                  ),
                ],
              ),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(36, 16, 36, 0),
            child: Text(
              _supported
                  ? '增益会保存在本机，调整后立即生效。'
                  : '增益会保存在本机。Windows 上均衡器不可用，'
                      '换到安卓上会按保存的值生效。',
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

// ------------------------------ 车载模式 ------------------------------------
// Follows the iOS car mode: black backdrop with the blurred cover, every
// size scaled by one unit so the page fits a single screen, oversized
// transport (88 side circles, 112 white play circle), a toggle row
// (shuffle / like / repeat one / queue) and a volume capsule.

class CarPage extends StatefulWidget {
  const CarPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<CarPage> createState() => _CarPageState();
}

class _CarPageState extends State<CarPage> {
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  void _showQueue(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => AnimatedBuilder(
        animation: player,
        builder: (context, _) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
                child: Row(
                  children: [
                    const Text(
                      '播放队列',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: player.queue.length,
                  itemBuilder: (context, i) {
                    final song = player.queue[i];
                    final playing = player.current?.id == song.id;
                    return InkWell(
                      onTap: () {
                        Navigator.pop(sheetContext);
                        player.playQueue(List.of(player.queue), i);
                      },
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 72),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Cover(url: song.cover, size: 56, radius: 10),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    song.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w600,
                                      color:
                                          playing ? context.sodaAccent : null,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 16,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (playing)
                              Icon(
                                CupertinoIcons.waveform,
                                color: context.sodaAccent,
                              ),
                          ],
                        ),
                      ),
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

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final song = player.current;
        final size = MediaQuery.sizeOf(context);
        final landscape = size.width > size.height;
        final unit = landscape
            ? min(max(min(size.height / 430, size.width / 920), 0.62), 1.0)
            : min(max(min(size.height / 860, size.width / 380), 0.62), 1.08);
        double s(double v) => v * unit;
        double f(double v) => max(12.0, v * unit);
        final coverSize = landscape
            ? min(250 * unit, min(size.height * 0.52, size.width * 0.34))
            : min(215 * unit, min(size.width * 0.62, size.height * 0.27));

        Widget topBar() => Row(
              children: [
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: s(16),
                    vertical: s(10),
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: Colors.white.withValues(alpha: 0.12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.car_fill,
                        size: f(16),
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                      SizedBox(width: s(6)),
                      Text(
                        '车载模式',
                        style: TextStyle(
                          fontSize: f(16),
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '退出车载模式',
                  onPressed: () => Navigator.pop(context),
                  iconSize: f(20),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.12),
                    foregroundColor: Colors.white.withValues(alpha: 0.9),
                    fixedSize: Size(max(44.0, s(52)), max(44.0, s(52))),
                    shape: CircleBorder(
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                  ),
                  icon: const Icon(CupertinoIcons.xmark),
                ),
              ],
            );

        Widget cover(Song song) => Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(s(28)),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.16),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: s(28),
                    offset: Offset(0, s(14)),
                  ),
                ],
              ),
              child: Cover(url: song.cover, size: coverSize, radius: s(28)),
            );

        Widget titles(Song song) => Column(
              children: [
                Text(
                  song.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: f(30),
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                SizedBox(height: s(6)),
                Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: f(19),
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ],
            );

        Widget lyricLine() {
          final lines = player.lyricLines;
          final i = player.lyricIndex;
          final current = i >= 0 && i < lines.length ? lines[i].text : ' ';
          final next =
              i + 1 >= 0 && i + 1 < lines.length ? lines[i + 1].text : ' ';
          return Column(
            children: [
              Container(
                constraints: BoxConstraints(minHeight: s(60)),
                alignment: Alignment.center,
                child: Text(
                  current,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: f(24),
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              SizedBox(height: s(4)),
              Container(
                constraints: BoxConstraints(minHeight: s(24)),
                alignment: Alignment.center,
                child: Text(
                  next,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: f(18),
                    color: Colors.white.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ],
          );
        }

        Widget progress() {
          final total = player.duration;
          final fraction = total.inMilliseconds <= 0
              ? 0.0
              : (player.position.inMilliseconds / total.inMilliseconds)
                  .clamp(0.0, 1.0)
                  .toDouble();
          final remaining = total - player.position;
          return Column(
            children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.3),
                  thumbColor: Colors.white,
                  trackHeight: max(6.0, s(8)),
                ),
                child: Slider(
                  value: fraction,
                  onChanged: total.inMilliseconds <= 0 ? null : (_) {},
                  onChangeEnd: total.inMilliseconds <= 0
                      ? null
                      : (v) => player.seek(
                            Duration(
                              milliseconds: (total.inMilliseconds * v).round(),
                            ),
                          ),
                ),
              ),
              SizedBox(height: s(2)),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _extraDurationText(player.position),
                    style: TextStyle(
                      fontSize: f(17),
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                  Text(
                    '-${_extraDurationText(remaining.isNegative ? Duration.zero : remaining)}',
                    style: TextStyle(
                      fontSize: f(17),
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ],
          );
        }

        Widget sideButton(IconData icon, String tooltip, VoidCallback onTap) {
          return IconButton(
            tooltip: tooltip,
            onPressed: onTap,
            iconSize: s(36),
            style: IconButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              foregroundColor: Colors.white,
              fixedSize: Size(s(88), s(88)),
              shape: CircleBorder(
                side: BorderSide(
                  color: Colors.white.withValues(alpha: 0.14),
                ),
              ),
            ),
            icon: Icon(icon),
          );
        }

        Widget transport() => Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                sideButton(
                  CupertinoIcons.backward_fill,
                  '上一首',
                  () => player.previous(),
                ),
                SizedBox(width: s(28)),
                IconButton(
                  tooltip: player.playing ? '暂停' : '播放',
                  onPressed: () => player.toggle(),
                  iconSize: s(60),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    fixedSize: Size(s(112), s(112)),
                    shape: const CircleBorder(),
                    shadowColor: Colors.black.withValues(alpha: 0.4),
                    elevation: 8,
                  ),
                  icon: Icon(
                    player.playing
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                  ),
                ),
                SizedBox(width: s(28)),
                sideButton(
                  CupertinoIcons.forward_fill,
                  '下一首',
                  () => player.next(),
                ),
              ],
            );

        Widget toggle(
          IconData icon,
          String label, {
          required bool active,
          Color tint = Colors.white,
          required VoidCallback onTap,
        }) {
          return Expanded(
            child: Container(
              constraints: BoxConstraints(minHeight: max(52.0, s(72))),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(s(20)),
                color: active
                    ? tint.withValues(alpha: 0.24)
                    : Colors.white.withValues(alpha: 0.10),
                border: Border.all(
                  color: active
                      ? tint.withValues(alpha: 0.35)
                      : Colors.white.withValues(alpha: 0.12),
                ),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(s(20)),
                  onTap: onTap,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: f(28),
                        color: active
                            ? tint
                            : Colors.white.withValues(alpha: 0.75),
                      ),
                      SizedBox(height: s(4)),
                      Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: f(15),
                          fontWeight: FontWeight.w600,
                          color: active
                              ? tint
                              : Colors.white.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        Widget toggles(Song song) => Row(
              children: [
                toggle(
                  CupertinoIcons.shuffle,
                  '随机',
                  active: player.shuffle,
                  onTap: () => setState(() {
                    player.shuffle = !player.shuffle;
                    if (player.shuffle) player.repeat = RepeatMode.all;
                  }),
                ),
                SizedBox(width: s(14)),
                toggle(
                  store.isLiked(song)
                      ? CupertinoIcons.heart_fill
                      : CupertinoIcons.heart,
                  '我喜欢',
                  active: store.isLiked(song),
                  tint: Colors.pink,
                  onTap: () => store.toggleLiked(song),
                ),
                SizedBox(width: s(14)),
                toggle(
                  CupertinoIcons.repeat_1,
                  '单曲循环',
                  active: player.repeat == RepeatMode.one,
                  onTap: () => setState(() {
                    player.repeat = player.repeat == RepeatMode.one
                        ? RepeatMode.all
                        : RepeatMode.one;
                    if (player.repeat == RepeatMode.one) {
                      player.shuffle = false;
                    }
                  }),
                ),
                SizedBox(width: s(14)),
                toggle(
                  CupertinoIcons.list_bullet,
                  '队列',
                  active: false,
                  onTap: () => _showQueue(context),
                ),
              ],
            );

        Widget volume() => Container(
              constraints: BoxConstraints(minHeight: max(44.0, s(56))),
              padding: EdgeInsets.symmetric(horizontal: s(20)),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: Colors.white.withValues(alpha: 0.10),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.12),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.speaker_fill,
                    size: f(20),
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                  SizedBox(width: s(14)),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: Colors.white,
                        inactiveTrackColor: Colors.white.withValues(alpha: 0.3),
                        thumbColor: Colors.white,
                        trackHeight: max(6.0, s(8)),
                      ),
                      child: Slider(
                        value: player.volume.clamp(0.0, 1.0).toDouble(),
                        onChanged: (v) => player.setVolume(v),
                      ),
                    ),
                  ),
                  SizedBox(width: s(14)),
                  Icon(
                    CupertinoIcons.speaker_3_fill,
                    size: f(20),
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ],
              ),
            );

        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (song?.cover != null && song!.cover!.isNotEmpty)
                Opacity(
                  opacity: 0.55,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
                    child: Image.network(
                      sodaCoverUrl(song.cover)!,
                      fit: BoxFit.cover,
                      cacheWidth: 1080,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.35),
                      Colors.black.withValues(alpha: 0.55),
                      Colors.black.withValues(alpha: 0.85),
                    ],
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    max(16.0, s(24)),
                    s(8),
                    max(16.0, s(24)),
                    s(12),
                  ),
                  child: Column(
                    children: [
                      topBar(),
                      SizedBox(height: s(12)),
                      if (song == null)
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                CupertinoIcons.car_fill,
                                size: s(64),
                                color: Colors.white.withValues(alpha: 0.4),
                              ),
                              SizedBox(height: s(12)),
                              Text(
                                '还没播放',
                                style: TextStyle(
                                  fontSize: f(30),
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                              ),
                              SizedBox(height: s(12)),
                              Text(
                                '先选一首歌，再进车载模式',
                                style: TextStyle(
                                  fontSize: f(20),
                                  color: Colors.white.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (landscape)
                        Expanded(
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    cover(song),
                                    SizedBox(height: s(12)),
                                    titles(song),
                                  ],
                                ),
                              ),
                              SizedBox(width: s(28)),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    lyricLine(),
                                    SizedBox(height: s(12)),
                                    progress(),
                                    SizedBox(height: s(12)),
                                    transport(),
                                    SizedBox(height: s(12)),
                                    toggles(song),
                                    SizedBox(height: s(12)),
                                    volume(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                cover(song),
                                SizedBox(height: s(12)),
                                titles(song),
                                SizedBox(height: s(12)),
                                lyricLine(),
                                SizedBox(height: s(12)),
                                progress(),
                                SizedBox(height: s(12)),
                                transport(),
                                SizedBox(height: s(12)),
                                toggles(song),
                                SizedBox(height: s(12)),
                                volume(),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------- 反馈与诊断 ------------------------------------

String _extraDesensitize(String text) {
  var out = text;
  out = out.replaceAll(RegExp(r'https?://\S+'), '[链接]');
  out = out.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+'), '[邮箱]');
  out = out.replaceAll(
    RegExp(r'(?:[A-Za-z]:\\|/)(?:[^\s/\\]+[\\/])+[^\s]*'),
    '[路径]',
  );
  out = out.replaceAll(RegExp(r'\b\d{7,}\b'), '[数字]');
  return out;
}

class DiagnosticsPage extends StatelessWidget {
  const DiagnosticsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(
      ClipboardData(text: _extraDesensitize(store.diagnostics.join('\n'))),
    );
    if (context.mounted) toast(context, '已复制脱敏记录');
  }

  Future<void> _clear(BuildContext context) async {
    final ok = await _extraConfirm(
      context,
      '清空诊断记录？',
      '清空后不能恢复，不影响你的歌单和下载。',
      '清空',
    );
    if (!ok) return;
    store.diagnostics.clear();
    await store.save();
    if (context.mounted) toast(context, '已清空');
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final records = store.diagnostics;
        return _extraScaffold(
          context,
          title: '反馈与诊断',
          child: ListView(
            children: [
              _extraSection(context, '概览', [
                ListTile(
                  leading: Icon(
                    CupertinoIcons.info_circle_fill,
                    color: context.sodaAccent,
                  ),
                  title: const Text('Soda'),
                  subtitle: const Text('版本 0.1.1'),
                ),
                ListTile(
                  leading:
                      Icon(CupertinoIcons.waveform, color: context.sodaAccent),
                  title: const Text('线路配置'),
                  subtitle: Text(store.lineConfigVersion),
                ),
                if (store.saveError != null)
                  ListTile(
                    leading: Icon(
                      CupertinoIcons.exclamationmark_triangle_fill,
                      color: context.sodaAccent,
                    ),
                    title: const Text('保存提醒'),
                    subtitle: Text(store.saveError!),
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 16, 36, 0),
                child: Text(
                  '这里记录播放失败等问题的简要信息，只保存在本机。'
                  '复制时会自动去掉链接、文件路径等隐私内容，'
                  '可以放心发给我们排查。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: _extraPrimaryButton(
                        context,
                        label: '复制脱敏记录',
                        icon: CupertinoIcons.doc_on_clipboard_fill,
                        onPressed:
                            records.isEmpty ? null : () => _copy(context),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(54),
                          shape: const StadiumBorder(),
                        ),
                        onPressed:
                            records.isEmpty ? null : () => _clear(context),
                        icon: const Icon(CupertinoIcons.trash, size: 18),
                        label: const Text(
                          '清空记录',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (records.isEmpty)
                _extraEmpty(
                  '暂无诊断记录，播放一切正常。',
                  icon: CupertinoIcons.checkmark_circle_fill,
                )
              else
                _extraSection(context, '记录（${records.length} 条）', [
                  for (var i = 0; i < records.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: SelectableText(
                        records[i],
                        style: const TextStyle(fontSize: 13, height: 1.45),
                      ),
                    ),
                  ],
                ]),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// ------------------------------ 存储空间 ------------------------------------

Future<List<Directory>> _extraCacheDirs() async {
  final dirs = <Directory>[];
  final seen = <String>{};
  try {
    final temp = await getTemporaryDirectory();
    if (seen.add(temp.path)) dirs.add(temp);
  } catch (_) {
    // 拿不到临时目录就跳过。
  }
  try {
    final cache = await getApplicationCacheDirectory();
    if (seen.add(cache.path)) dirs.add(cache);
  } catch (_) {
    // 拿不到缓存目录就跳过。
  }
  return dirs;
}

class StoragePage extends StatefulWidget {
  const StoragePage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  int? _downloadBytes;
  int? _cacheBytes;
  bool _clearing = false;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final downloadBytes = await _extraDirBytes(await _extraDownloadsDir());
    var cacheBytes = 0;
    for (final dir in await _extraCacheDirs()) {
      cacheBytes += await _extraDirBytes(dir);
    }
    if (!mounted) return;
    setState(() {
      _downloadBytes = downloadBytes;
      _cacheBytes = cacheBytes;
    });
  }

  Future<void> _clearCache() async {
    if (_clearing) return;
    final ok = await _extraConfirm(
      context,
      '清理缓存？',
      '会删除临时缓存文件，已下载和导入的歌曲不会受影响。',
      '清理',
    );
    if (!ok || !mounted) return;
    setState(() => _clearing = true);
    var freed = 0;
    for (final dir in await _extraCacheDirs()) {
      try {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(followLinks: false)) {
          // 双保险：下载目录里的文件永远不删。
          if (entity.path.contains('/Downloads/') ||
              entity.path.contains(r'\Downloads\')) {
            continue;
          }
          if (store.downloads.any((s) => s.localPath == entity.path)) {
            continue;
          }
          try {
            var bytes = 0;
            if (entity is File) {
              bytes = await entity.length();
            } else if (entity is Directory) {
              bytes = await _extraDirBytes(entity);
            }
            await entity.delete(recursive: true);
            freed += bytes;
          } catch (_) {
            // 正在使用的缓存文件删不掉就跳过。
          }
        }
      } catch (_) {
        // 某个缓存目录读不了就跳过，不影响其他目录。
      }
    }
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await _refresh();
    if (!mounted) return;
    setState(() => _clearing = false);
    toast(
      context,
      freed > 0 ? '已清理 ${_extraFormatBytes(freed)} 缓存' : '没有可清理的缓存',
    );
  }

  /// 8pt capsule: secondary track, accent fill for the download share.
  Widget _usageBar(BuildContext context) {
    final downloads = _downloadBytes ?? 0;
    final total = downloads + (_cacheBytes ?? 0);
    final fraction = total <= 0 ? 0.0 : downloads / total;
    return Container(
      height: 8,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Theme.of(
          context,
        ).colorScheme.onSurfaceVariant.withValues(alpha: 0.2),
      ),
      child: FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: fraction.clamp(0.0, 1.0).toDouble(),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: context.sodaAccent,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        return _extraScaffold(
          context,
          title: '存储空间',
          actions: [
            IconButton(
              icon: const Icon(CupertinoIcons.arrow_clockwise),
              tooltip: '刷新',
              onPressed: _refresh,
            ),
          ],
          child: ListView(
            children: [
              _extraSection(context, '概览', [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          const Text(
                            'Soda 占用',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            (_downloadBytes == null || _cacheBytes == null)
                                ? '计算中…'
                                : _extraFormatBytes(
                                    _downloadBytes! + _cacheBytes!,
                                  ),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _usageBar(context),
                      const SizedBox(height: 8),
                      Text(
                        '已下载 ${_extraFormatBytes(_downloadBytes ?? 0)} · '
                        '缓存 ${_extraFormatBytes(_cacheBytes ?? 0)}',
                        style: TextStyle(
                          fontSize: 13,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ]),
              _extraSection(context, '已下载', [
                ListTile(
                  leading: Icon(
                    CupertinoIcons.arrow_down_circle_fill,
                    color: context.sodaAccent,
                  ),
                  title: Text('已下载 ${store.downloads.length} 首'),
                  subtitle: Text(
                    _downloadBytes == null
                        ? '占用计算中…'
                        : '下载占用 ${_extraFormatBytes(_downloadBytes!)}',
                  ),
                  trailing: const Icon(CupertinoIcons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          DownloadsPage(store: store, player: player),
                    ),
                  ).then((_) => _refresh()),
                ),
              ]),
              _extraSection(context, '缓存', [
                ListTile(
                  leading: Icon(
                    CupertinoIcons.folder_fill,
                    color: context.sodaAccent,
                  ),
                  title: const Text('临时缓存'),
                  subtitle: Text(
                    _cacheBytes == null
                        ? '占用计算中…'
                        : '缓存占用 ${_extraFormatBytes(_cacheBytes!)}',
                  ),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: _extraPrimaryButton(
                  context,
                  label: _clearing ? '正在清理…' : '清理缓存',
                  icon: CupertinoIcons.trash,
                  onPressed: _clearing ? null : _clearCache,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 16, 36, 0),
                child: Text(
                  '清理缓存只删临时文件，不会删已下载和导入的歌曲。'
                  '想释放更多空间，可以在「已下载 / 本地」里删除不需要的歌。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// ----------------------------- 帮助与隐私 -----------------------------------

class HelpPage extends StatelessWidget {
  const HelpPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  Widget _row(BuildContext context, IconData icon, String title, String body) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: Icon(icon, color: context.sodaAccent),
      title: Text(
        title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          body,
          style: TextStyle(
            fontSize: 15,
            height: 1.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '帮助与隐私',
      child: ListView(
        children: [
          _extraSection(context, '怎么用', [
            _row(
              context,
              CupertinoIcons.search,
              '搜歌与播放',
              '在搜索里输入歌名或歌手，点一首歌就会开始播放。'
                  '播放页可以切换音质，拿不到所选档位时会自动降到能播的最高档。',
            ),
            _row(
              context,
              CupertinoIcons.heart_fill,
              '喜欢与歌单',
              '点爱心把歌收进「我喜欢的音乐」，也可以建自己的歌单慢慢整理。',
            ),
            _row(
              context,
              CupertinoIcons.arrow_down_circle_fill,
              '下载与离线',
              '把喜欢的歌下载下来，在「已下载 / 本地」里打开离线模式，'
                  '没网也能听。删除已下载歌曲时，本地文件会一起删掉。',
            ),
            _row(
              context,
              CupertinoIcons.folder_fill,
              '导入本地音频',
              '在「已下载 / 本地」里点「导入本地音频」，'
                  '选好本机文件就会复制进来，之后离线也能播。',
            ),
            _row(
              context,
              CupertinoIcons.waveform,
              '音效',
              '在「音效」里选预设或自己调五段增益。'
                  '均衡器在安卓上即时生效；Windows 上不可用，增益只保存、不生效。',
            ),
            _row(
              context,
              CupertinoIcons.chart_bar_fill,
              '听歌报告',
              '听得越多，报告越准。最常听的歌曲和歌手都在「听歌报告」里，'
                  '点任意一首就能播放，也可以把报告分享出去。',
            ),
          ]),
          _extraSection(context, '播不了怎么办', [
            _row(
              context,
              CupertinoIcons.arrow_clockwise,
              '先换一首或重试',
              '个别歌曲暂时播不了时，先换一首歌，或稍等一会儿再点回来。',
            ),
            _row(
              context,
              CupertinoIcons.waveform,
              '更新线路配置',
              '如果很多歌都播不了，去设置里点「更新线路配置」，'
                  '更新完成后再试，通常就能恢复。',
            ),
            _row(
              context,
              CupertinoIcons.arrow_down_circle_fill,
              '检查离线模式',
              '离线模式开启时，没下载的歌播不了。'
                  '关掉离线模式，或先把歌下载下来再听。',
            ),
            _row(
              context,
              CupertinoIcons.doc_text_fill,
              '反馈问题',
              '还是不行的话，去「反馈与诊断」复制一份脱敏记录发给我们，'
                  '里面不含你的隐私，能帮我们更快定位问题。',
            ),
          ]),
          _extraSection(context, '隐私', [
            _row(
              context,
              CupertinoIcons.lock_fill,
              '资料保存在本机',
              '我喜欢的音乐、歌单、播放记录、下载和设置都保存在你的设备上。'
                  '搜索和播放需要联网，但你的资料库不会被上传。',
            ),
            _row(
              context,
              CupertinoIcons.person_fill,
              '不需要账号密码',
              'Soda 不要求你注册或登录，也不会向你要任何账号的密码。',
            ),
            _row(
              context,
              CupertinoIcons.doc_text_fill,
              '诊断记录',
              '诊断记录只保存在本机，复制时会自动去掉链接、'
                  '文件路径等隐私内容。不想留着随时可以清空。',
            ),
            _row(
              context,
              CupertinoIcons.share,
              '分享由你决定',
              '听歌报告只有在你主动点分享时才会发出去，'
                  '不点分享，什么都不会离开你的设备。',
            ),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

// ------------------------------ 首次引导 ------------------------------------

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _controller = PageController();
  int _page = 0;

  static const _pages = <(IconData, String, String)>[
    (
      CupertinoIcons.music_note,
      '欢迎使用 Soda',
      '搜歌、听歌、收藏，都在一个干净的播放器里。\n打开就能听，不用注册。',
    ),
    (
      CupertinoIcons.arrow_down_circle_fill,
      '下载与离线',
      '把喜欢的歌下载下来，没网也能听。\n也可以导入本机音频，和下载的歌放在一起。',
    ),
    (CupertinoIcons.lock_fill, '你的资料只在你的设备上', '喜欢、歌单和播放记录都保存在本机，\n听歌报告也只属于你。'),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_page >= _pages.length - 1) {
      widget.onDone();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _page == _pages.length - 1;
    return _extraScaffold(
      context,
      title: '',
      showBack: false,
      actions: [
        if (!isLast)
          TextButton(
            onPressed: widget.onDone,
            child: const Text('跳过', style: TextStyle(fontSize: 16)),
          ),
      ],
      child: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _controller,
              itemCount: _pages.length,
              onPageChanged: (index) => setState(() => _page = index),
              itemBuilder: (context, index) {
                final (icon, title, body) = _pages[index];
                return Padding(
                  padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 104,
                        height: 104,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              context.sodaAccentLight,
                              context.sodaAccent,
                              context.sodaAccentDeep
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: context.sodaAccent.withValues(alpha: 0.30),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Icon(icon, size: 44, color: Colors.white),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        body,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.45,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < _pages.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: i == _page ? 22 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: i == _page
                        ? context.sodaAccent
                        : context.sodaAccent.withValues(alpha: 0.25),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Row(
              children: [
                if (_page > 0)
                  TextButton(
                    onPressed: () => _controller.previousPage(
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                    ),
                    child: const Text('上一步', style: TextStyle(fontSize: 17)),
                  ),
                Expanded(
                  child: _extraPrimaryButton(
                    context,
                    label: isLast ? '开始听歌' : '下一步',
                    height: 52,
                    onPressed: _next,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
