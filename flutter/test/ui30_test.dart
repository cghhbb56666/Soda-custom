import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soda/main.dart';

Song _song(String name, String artist, {int seconds = 214}) => Song(
      name: name,
      artist: artist,
      line: Line.one,
      handle: name,
      durationMS: seconds * 1000,
    );

Widget _host(Widget child, {bool reducedMotion = false, bool dark = false}) {
  return MaterialApp(
    theme: ThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: ColorScheme.fromSeed(
        seedColor: sodaRed,
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
      scaffoldBackgroundColor:
          dark ? const Color(0xFF101112) : const Color(0xFFF6F5F2),
    ),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reducedMotion),
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  group('breakpoints', () {
    test('window classes step up at 600 / 1024 / 1280', () {
      expect(SodaBreakpoints.layoutFor(390), SodaShellLayout.compact);
      expect(SodaBreakpoints.layoutFor(599), SodaShellLayout.compact);
      expect(SodaBreakpoints.layoutFor(600), SodaShellLayout.medium);
      expect(SodaBreakpoints.layoutFor(1023), SodaShellLayout.medium);
      expect(SodaBreakpoints.layoutFor(1024), SodaShellLayout.expanded);
      expect(SodaBreakpoints.layoutFor(1280), SodaShellLayout.wide);
      expect(SodaBreakpoints.layoutFor(1920), SodaShellLayout.wide);
    });

    test('side nav only from expanded up; column widens with window', () {
      expect(SodaBreakpoints.usesSideNav(SodaShellLayout.compact), isFalse);
      expect(SodaBreakpoints.usesSideNav(SodaShellLayout.medium), isFalse);
      expect(SodaBreakpoints.usesSideNav(SodaShellLayout.expanded), isTrue);
      expect(SodaBreakpoints.usesSideNav(SodaShellLayout.wide), isTrue);
      final widths =
          SodaShellLayout.values.map(SodaBreakpoints.contentMaxWidth).toList();
      expect(widths, orderedEquals([...widths]..sort()));
      expect(widths.first, SodaLayout.contentMaxWidth);
    });

    test('five destinations in Soda 5.0 order', () {
      expect(
        sodaNavDestinations.map((d) => d.label).toList(),
        ['搜索', '漫游', 'Soda', '资料库', '设置'],
      );
    });

    test('two-column split keeps order down each column', () {
      final (left, right) = SodaTwoColumn.splitIndices(6);
      expect(left, [0, 2, 4]);
      expect(right, [1, 3, 5]);
      final (l1, r1) = SodaTwoColumn.splitIndices(1);
      expect(l1, [0]);
      expect(r1, isEmpty);
    });
  });

  group('tokens', () {
    test('type ramp matches the shared scale', () {
      expect(SodaType.largeTitle(Colors.black).fontSize, 34);
      expect(SodaType.title(Colors.black).fontSize, 22);
      expect(SodaType.headline(Colors.black).fontSize, 17);
      expect(SodaType.body(Colors.black).fontSize, 15);
      expect(SodaType.footnote(Colors.black).fontSize, 13);
      expect(SodaType.caption(Colors.black).fontSize, 11);
    });

    test('six lyric styles, no accent-bar wording', () {
      expect(PlayerStyle.values.length, 6);
      for (final style in PlayerStyle.values) {
        expect(style.label, isNotEmpty);
        expect(style.detail, isNot(contains('强调条')));
        expect(style.detail, isNot(contains('红杠')));
      }
    });

    test('visible copy carries no banned terms', () {
      const banned = ['音源', '解锁', 'VIP', '期望音质'];
      for (final path in [
        'lib/main.dart',
        'lib/ui30.dart',
        'lib/lyrics_styles.dart',
        'lib/extra_pages.dart',
      ]) {
        final source = File(path).readAsStringSync();
        for (final word in banned) {
          expect(source.contains(word), isFalse,
              reason: '$path must not contain $word');
        }
      }
    });
  });

  testWidgets('motion collapses under reduced-motion', (tester) async {
    late Duration normal, reduced;
    await tester.pumpWidget(_host(Builder(builder: (context) {
      normal = SodaMotion.of(context, SodaMotion.standard);
      return const SizedBox();
    })));
    await tester.pumpWidget(_host(
      Builder(builder: (context) {
        reduced = SodaMotion.of(context, SodaMotion.standard);
        return const SizedBox();
      }),
      reducedMotion: true,
    ));
    expect(normal, SodaMotion.standard);
    expect(reduced, Duration.zero);
  });

  testWidgets('pressable: tap, semantics and keyboard activation',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(Center(
      child: SodaPressable(
        onTap: () => taps++,
        semanticLabel: '播放',
        child: const SizedBox(width: 80, height: 44, child: Text('播放')),
      ),
    )));
    await tester.tap(find.text('播放'));
    expect(taps, 1);
    expect(
      tester.getSemantics(find.byType(SodaPressable)),
      matchesSemantics(
        label: '播放',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
      ),
    );
    // Tab-focus then Enter activates, as on Windows.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 2);
  });

  testWidgets('segmented control reports selection', (tester) async {
    var value = '单曲';
    await tester.pumpWidget(_host(StatefulBuilder(
      builder: (context, setState) => Center(
        child: SodaSegmented<String>(
          options: const [('单曲', '单曲'), ('歌手', '歌手'), ('专辑', '专辑')],
          value: value,
          onChanged: (v) => setState(() => value = v),
        ),
      ),
    )));
    await tester.tap(find.text('专辑'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(value, '专辑');
  });

  testWidgets('side nav selects tabs and toggles the queue', (tester) async {
    var tab = 0;
    var queueToggles = 0;
    await tester.pumpWidget(_host(SizedBox(
      width: SodaBreakpoints.sideNavWidth,
      height: 700,
      child: SodaSideNav(
        tab: tab,
        onSelect: (i) => tab = i,
        queueOpen: false,
        queueCount: 3,
        onToggleQueue: () => queueToggles++,
      ),
    )));
    // Brand mark also reads Soda; the destination is last.
    await tester.tap(find.text('Soda').last);
    expect(tab, 2);
    await tester.tap(find.text('资料库'));
    expect(tab, 3);
    await tester.tap(find.text('设置'));
    expect(tab, 4);
    expect(find.textContaining('Ctrl 1–5'), findsOneWidget);
    await tester.tap(find.text('播放队列'));
    expect(queueToggles, 1);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('queue panel: current row, jump and remove', (tester) async {
    final songs = [_song('甲', '歌手一'), _song('乙', '歌手二'), _song('丙', '歌手三')];
    int? jumped, removed;
    var closed = false;
    await tester.pumpWidget(_host(SizedBox(
      width: SodaBreakpoints.queuePanelWidth,
      height: 600,
      child: SodaQueuePanel(
        songs: songs,
        currentIndex: 1,
        playing: true,
        onTapSong: (i) => jumped = i,
        onRemove: (i) => removed = i,
        onClose: () => closed = true,
      ),
    )));
    expect(find.byType(SodaEqualizer), findsOneWidget);
    await tester.tap(find.text('丙'));
    expect(jumped, 2);
    await tester.tap(find.byIcon(CupertinoIcons.xmark).last);
    expect(removed, 2);
    await tester.tap(find.byIcon(CupertinoIcons.xmark).first);
    expect(closed, isTrue);
  });

  testWidgets('queue panel empty state', (tester) async {
    await tester.pumpWidget(_host(SizedBox(
      width: SodaBreakpoints.queuePanelWidth,
      height: 500,
      child: SodaQueuePanel(
        songs: const [],
        currentIndex: -1,
        playing: false,
        onTapSong: (_) {},
        onRemove: (_) {},
        onClose: () {},
      ),
    )));
    expect(find.text('还没有歌曲'), findsOneWidget);
  });

  testWidgets('song row shows equalizer only on the playing row',
      (tester) async {
    await tester.pumpWidget(_host(Column(
      children: [
        SongRow(song: _song('正在播', '歌手'), onTap: () {}, playing: true),
        SongRow(song: _song('下一首', '歌手'), onTap: () {}),
      ],
    )));
    expect(find.byType(SodaEqualizer), findsOneWidget);
    expect(find.text('3:34'), findsOneWidget);
  });

  testWidgets('two column only when wide', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    Widget probe(double width) => _host(Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: const SodaTwoColumn(children: [
              SizedBox(key: Key('a'), height: 40, child: Text('甲组')),
              SizedBox(key: Key('b'), height: 40, child: Text('乙组')),
            ]),
          ),
        ));
    await tester.pumpWidget(probe(500));
    expect(tester.getTopLeft(find.byKey(const Key('b'))).dy,
        greaterThan(tester.getTopLeft(find.byKey(const Key('a'))).dy));
    await tester.pumpWidget(probe(1000));
    expect(tester.getTopLeft(find.byKey(const Key('b'))).dx,
        greaterThan(tester.getTopLeft(find.byKey(const Key('a'))).dx));
    expect(tester.getTopLeft(find.byKey(const Key('b'))).dy,
        tester.getTopLeft(find.byKey(const Key('a'))).dy);
  });

  testWidgets('shell: bottom capsule on phone, side nav + queue on desktop',
      (tester) async {
    final store = Store()..onboarded = true;
    final player = PlayerCtl(store);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    await tester
        .pumpWidget(MaterialApp(home: Shell(store: store, player: player)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SodaSideNav), findsNothing);
    expect(find.text('漫游'), findsWidgets);
    // Bottom capsule carries all five destinations.
    for (final label in ['搜索', '漫游', 'Soda', '资料库', '设置']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(
        tester
            .widgetList<IndexedStack>(find.descendant(
                of: find.byType(Shell), matching: find.byType(IndexedStack)))
            .first
            .index,
        0);

    tester.view.physicalSize = const Size(1440, 900);
    await tester
        .pumpWidget(MaterialApp(home: Shell(store: store, player: player)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SodaSideNav), findsOneWidget);
    expect(find.byType(SodaQueuePanel), findsNothing);
    await tester.tap(find.text('播放队列'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SodaQueuePanel), findsOneWidget);
    Future<void> ctrlDigit(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(milliseconds: 400));
    }

    int shellIndex() => tester
        .widgetList<IndexedStack>(find.descendant(
            of: find.byType(Shell), matching: find.byType(IndexedStack)))
        .first
        .index!;

    // Ctrl+3 is the Soda home tab, Ctrl+4 the library, Ctrl+5 mine.
    await ctrlDigit(LogicalKeyboardKey.digit3);
    expect(shellIndex(), 2);
    expect(find.text('快速开始'), findsOneWidget);
    await ctrlDigit(LogicalKeyboardKey.digit4);
    expect(shellIndex(), 3);
    expect(find.text('我喜欢的音乐'), findsWidgets);
    await ctrlDigit(LogicalKeyboardKey.digit5);
    expect(shellIndex(), 4);
    expect(find.text('设置、音质、播放、外观和数据都在这里。'), findsWidgets);
    await ctrlDigit(LogicalKeyboardKey.digit1);
    expect(shellIndex(), 0);
    await ctrlDigit(LogicalKeyboardKey.digit2);
    expect(shellIndex(), 1);
  });

  testWidgets('roam keeps discovery, drops entry/quick/liked stacking',
      (tester) async {
    final store = Store()..liked.add(_song('喜欢的歌', '歌手'));
    final player = PlayerCtl(store);
    addTearDown(player.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: RoamPage(store: store, player: player))));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('为你漫游'), findsOneWidget);
    expect(find.byType(Soda30EntrySection), findsNothing);
    expect(find.text('快捷入口'), findsNothing);
    // The liked stack is gone; liked songs live in the library.
    expect(find.text('我喜欢的音乐'), findsNothing);
  });
}
