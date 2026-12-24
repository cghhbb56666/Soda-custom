import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(String handle, {String artist = '歌手一'}) => Song(
      name: '歌$handle',
      artist: artist,
      durationMS: 180000,
      line: Line.one,
      handle: handle,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Store store;
  late PlayerCtl player;
  var disposed = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = Store()
      ..offline = true
      ..onboarded = true;
    disposed = false;
    player = PlayerCtl(store);
    PlayerCtl.debugResolve =
        (s, _) async => 'https://example.invalid/${s.handle}.mp3';
    PlayerCtl.debugPlayerStage = (_, __) async {};
  });

  tearDown(() {
    if (!disposed) player.dispose();
    PlayerCtl.debugResolve = null;
    PlayerCtl.debugPlayerStage = null;
  });

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    disposed = true;
  }

  group('backup reminder (5.0)', () {
    test('due only with something to lose and a month gone', () {
      final now = DateTime(2026, 12, 21);
      expect(store.backupDue(now: now), isFalse);
      store.liked.add(song('1'));
      expect(store.backupDue(now: now), isTrue);
      store.lastBackupExportMs =
          now.subtract(const Duration(days: 29)).millisecondsSinceEpoch;
      expect(store.backupDue(now: now), isFalse);
      store.lastBackupExportMs =
          now.subtract(const Duration(days: 31)).millisecondsSinceEpoch;
      expect(store.backupDue(now: now), isTrue);
    });

    test('export stamp persists through save and load', () async {
      store.markBackupExported(now: DateTime(2026, 12, 21));
      await store.save();
      final restored = Store();
      await restored.load();
      expect(restored.lastBackupExportMs,
          DateTime(2026, 12, 21).millisecondsSinceEpoch);
    });

    testWidgets('reminder sends the user to the 我的 tab (index 4)',
        (tester) async {
      store.liked.add(song('1'));
      await tester
          .pumpWidget(MaterialApp(home: Shell(store: store, player: player)));
      await tester.pumpAndSettle();
      expect(find.text('该备份歌单了'), findsOneWidget);
      await tester.tap(find.text('去设置导出'));
      await tester.pumpAndSettle();
      // 我的 page header subtitle is on screen, dialog gone.
      expect(find.text('该备份歌单了'), findsNothing);
      expect(find.text('设置、音质、播放、外观和数据都在这里。'), findsOneWidget);
      await finish(tester);
    });
  });

  group('queue events (4.0)', () {
    test('playQueue and setQueue both record queueChanged', () async {
      final data = Soda30Data.instance;
      await data.load();
      int queueEvents() =>
          data.events.where((e) => e.type == SodaEventType.queueChanged).length;
      final before = queueEvents();
      await player.playQueue([song('1'), song('2')], 0);
      player
          .setQueue([song('1'), song('2'), song('3')], source: 'radio-refill');
      expect(queueEvents(), before + 2);
      expect(player.queue.length, 3);
      expect(
          data.events
              .where((e) => e.type == SodaEventType.queueChanged)
              .last
              .source,
          'radio-refill:3');
    });
  });

  group('queue panel numbering and locate (6.0)', () {
    testWidgets('rows are numbered and locate returns to current',
        (tester) async {
      final songs = [for (var i = 0; i < 30; i++) song('$i')];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 340,
            height: 420,
            child: SodaQueuePanel(
              songs: songs,
              currentIndex: 25,
              playing: true,
              onTapSong: (_) {},
              onRemove: (_) {},
              onClose: () {},
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      // Opens on the playing song (numbered 26), not the head.
      expect(find.text('26'), findsOneWidget);
      expect(find.text('歌25'), findsOneWidget);
      // Scroll away to the head, then locate brings it back.
      await tester.drag(find.byType(ListView), const Offset(0, 4000));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('歌25'), findsNothing);
      await tester.tap(find.bySemanticsLabel('定位当前歌曲'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('歌25'), findsOneWidget);
      await finish(tester);
    });
  });

  group('player Windows chords and search back (6.0)', () {
    testWidgets('Ctrl+L toggles lyrics and Ctrl+Q opens numbered queue',
        (tester) async {
      await player.playQueue([song('1'), song('2')], 0);
      await tester.pumpWidget(
          MaterialApp(home: PlayerPage(store: store, player: player)));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(LyricsView), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('播放队列'), findsOneWidget);
      expect(find.text('定位当前'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Android back clears a typed search first', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SearchPage(store: store, player: player, isActive: true)),
      ));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '周杰伦');
      await tester.pump();
      final navigator =
          tester.state<NavigatorState>(find.byType(Navigator).first);
      await navigator.maybePop();
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, isEmpty);
      expect(find.byType(SearchPage), findsOneWidget);
      await finish(tester);
    });
  });
}
