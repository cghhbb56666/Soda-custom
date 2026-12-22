import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soda/main.dart';

// Golden screenshots for the UI 3.0 surfaces. Chinese text needs a CJK
// font: the test host's Noto Sans CJK is loaded when present, otherwise
// the goldens skip instead of rendering tofu boxes. Regenerate with
// `flutter test --update-goldens test/ui30_golden_test.dart`.

const _fontPath = '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc';
const _fontFamily = 'NotoSansCJK';

Future<bool> _loadFont() async {
  final file = File(_fontPath);
  if (!file.existsSync()) return false;
  final bytes = await file.readAsBytes();
  final loader = FontLoader(_fontFamily)
    ..addFont(Future.value(ByteData.view(bytes.buffer)));
  await loader.load();
  // Icon fonts are not auto-loaded in tests; pull them from the test
  // asset bundle when present so icons render instead of boxes.
  const iconFonts = {
    'MaterialIcons': 'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
    'packages/cupertino_icons/CupertinoIcons':
        'build/unit_test_assets/packages/cupertino_icons/assets/CupertinoIcons.ttf',
  };
  for (final entry in iconFonts.entries) {
    final iconFile = File(entry.value);
    if (!iconFile.existsSync()) continue;
    final iconBytes = await iconFile.readAsBytes();
    final iconLoader = FontLoader(entry.key)
      ..addFont(Future.value(ByteData.view(iconBytes.buffer)));
    await iconLoader.load();
  }
  return true;
}

Song _song(String name, String artist, int seconds) => Song(
      name: name,
      artist: artist,
      line: Line.one,
      handle: name,
      durationMS: seconds * 1000,
    );

ThemeData _theme() => ThemeData(
      useMaterial3: true,
      fontFamily: _fontFamily,
      colorScheme: ColorScheme.fromSeed(seedColor: sodaRed),
      scaffoldBackgroundColor: const Color(0xFFF6F5F2),
    );

Widget _scene(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme(),
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Scaffold(body: SodaBackground(child: child)),
      ),
    );

void main() {
  late bool hasFont;
  setUpAll(() async => hasFont = await _loadFont());

  void size(WidgetTester tester, Size value) {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = value * 2;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('golden: compact library surface', (tester) async {
    if (!hasFont) markTestSkipped('No CJK font on this host');
    size(tester, const Size(390, 780));
    final songs = [
      _song('晴天', '周杰伦', 269),
      _song('起风了', '买辣椒也用券', 325),
      _song('光年之外', '邓紫棋', 235),
      _song('夜曲', '周杰伦', 226),
    ];
    await tester.pumpWidget(_scene(SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(top: 8),
        children: [
          const PageHeader(
            eyebrow: 'Soda · Library',
            title: '资料库',
            subtitle: '喜欢、歌单、下载和本地音乐都在这里。',
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: QuickAction(
                    title: '我喜欢的音乐',
                    detail: '点亮的歌曲',
                    icon: CupertinoIcons.heart_fill,
                    count: 128,
                    emphasized: true,
                    onTap: () {},
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: QuickAction(
                    title: '最近播放',
                    detail: '刚刚听过',
                    icon: CupertinoIcons.clock_fill,
                    count: 42,
                    onTap: () {},
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: SectionHeader(title: '最近播放', subtitle: '点封面直接播放'),
          ),
          for (var i = 0; i < songs.length; i++)
            SongRow(song: songs[i], onTap: () {}, playing: i == 0),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                SodaPillButton(
                  label: '播放全部',
                  icon: CupertinoIcons.play_fill,
                  primary: true,
                  onTap: () {},
                ),
                const SizedBox(width: 12),
                SodaSegmented<String>(
                  options: const [('单曲', '单曲'), ('歌手', '歌手')],
                  value: '单曲',
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ],
      ),
    )));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/ui30_compact.png'),
    );
  });

  testWidgets('golden: desktop side nav, content and queue panel',
      (tester) async {
    if (!hasFont) markTestSkipped('No CJK font on this host');
    size(tester, const Size(1440, 900));
    final songs = [
      _song('晴天', '周杰伦', 269),
      _song('起风了', '买辣椒也用券', 325),
      _song('光年之外', '邓紫棋', 235),
      _song('夜曲', '周杰伦', 226),
      _song('稻香', '周杰伦', 223),
    ];
    await tester.pumpWidget(_scene(Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: SodaBreakpoints.sideNavWidth,
          child: SodaSideNav(
            tab: 3,
            onSelect: (_) {},
            queueOpen: true,
            queueCount: songs.length,
            onToggleQueue: () {},
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(top: 8),
            children: [
              const PageHeader(
                eyebrow: 'Soda · Library',
                title: '资料库',
                subtitle: '宽屏双栏：设置分组与快捷入口并排展开。',
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SodaTwoColumn(
                  children: [
                    QuickAction(
                      title: '我喜欢的音乐',
                      detail: '点亮的歌曲',
                      icon: CupertinoIcons.heart_fill,
                      count: 128,
                      emphasized: true,
                      onTap: () {},
                    ),
                    QuickAction(
                      title: '最近播放',
                      detail: '刚刚听过',
                      icon: CupertinoIcons.clock_fill,
                      count: 42,
                      onTap: () {},
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: SectionHeader(title: '最近播放'),
              ),
              for (var i = 0; i < songs.length; i++)
                SongRow(song: songs[i], onTap: () {}, playing: i == 1),
            ],
          ),
        ),
        SizedBox(
          width: SodaBreakpoints.queuePanelWidth,
          child: SodaQueuePanel(
            songs: songs,
            currentIndex: 1,
            playing: true,
            onTapSong: (_) {},
            onRemove: (_) {},
            onClose: () {},
          ),
        ),
      ],
    )));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/ui30_desktop.png'),
    );
  });

  testWidgets('golden: player lyrics, classic style', (tester) async {
    if (!hasFont) markTestSkipped('No CJK font on this host');
    size(tester, const Size(390, 780));
    final store = Store()
      ..onboarded = true
      ..style = PlayerStyle.classic;
    final player = PlayerCtl(store);
    final song = _song('晴天', '周杰伦', 269);
    player.queue = [song];
    player.index = 0;
    player.playing = true;
    player.position = const Duration(seconds: 42);
    player.duration = const Duration(seconds: 269);
    player.lyricLines = [
      LyricLine(30, '故事的小黄花'),
      LyricLine(34, '从出生那年就飘着'),
      LyricLine(38, '童年的荡秋千'),
      LyricLine(42, '随记忆一直晃到现在'),
      LyricLine(46, '吹着前奏望着天空'),
      LyricLine(50, '我想起花瓣试着掉落'),
    ];
    await tester.pumpWidget(_scene(
      PlayerPage(store: store, player: player),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    // The audio player's initial stream events reset these in tests;
    // set the scene state again and rebuild.
    player.playing = true;
    player.position = const Duration(seconds: 42);
    player.duration = const Duration(seconds: 269);
    player.notifyListeners();
    await tester.pump(const Duration(milliseconds: 100));
    // Tap the artwork to switch to lyrics.
    await tester.tap(find.byType(Cover).first);
    await tester.pump(const Duration(milliseconds: 500));
    // Let the lyric follow-scroll land before capturing.
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/ui30_player_lyrics.png'),
    );
  });
}
