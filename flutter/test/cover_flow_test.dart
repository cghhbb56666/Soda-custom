import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(String handle, {String name = '歌', String artist = '歌手'}) =>
    Song(name: '$name$handle', artist: artist, line: Line.one, handle: handle);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CoverFlowMath', () {
    test('centre is flat and full size', () {
      final t = CoverFlowMath.transform(0);
      expect(t.rotationRadians, 0);
      expect(t.scale, 1);
      expect(t.xFactor, 0);
      expect(t.opacity, 1);
    });

    test('sides mirror each other', () {
      final left = CoverFlowMath.transform(-2);
      final right = CoverFlowMath.transform(2);
      expect(left.rotationRadians, closeTo(-right.rotationRadians, 0.001));
      expect(left.xFactor, closeTo(-right.xFactor, 0.001));
      expect(left.scale, right.scale);
      expect(left.opacity, right.opacity);
    });

    test('farther is smaller, darker and more transparent', () {
      var previous = CoverFlowMath.transform(0);
      for (final d in [0.5, 1.0, 2.0, 3.0, 4.0]) {
        final t = CoverFlowMath.transform(d);
        expect(t.scale, lessThan(previous.scale));
        expect(t.opacity, lessThan(previous.opacity));
        expect(t.brightness, lessThanOrEqualTo(previous.brightness));
        previous = t;
      }
    });

    test('transform is continuous, never stepped', () {
      for (var base = -3.0; base <= 3.0; base += 0.25) {
        final a = CoverFlowMath.transform(base);
        final b = CoverFlowMath.transform(base + 0.01);
        expect((b.rotationRadians - a.rotationRadians).abs(), lessThan(0.02));
        expect((b.xFactor - a.xFactor).abs(), lessThan(0.05));
        expect((b.scale - a.scale).abs(), lessThan(0.01));
      }
    });

    test('snap uses inertia and clamps to the queue', () {
      expect(
          CoverFlowMath.snapTarget(
              offset: 5, velocityItemsPerSecond: 0.5, count: 100),
          5);
      expect(
          CoverFlowMath.snapTarget(
              offset: 5, velocityItemsPerSecond: 20, count: 100),
          9);
      expect(
          CoverFlowMath.snapTarget(
              offset: 1, velocityItemsPerSecond: -50, count: 100),
          0);
      expect(
          CoverFlowMath.snapTarget(
              offset: 98, velocityItemsPerSecond: 50, count: 100),
          99);
      expect(
          CoverFlowMath.snapTarget(
              offset: 0, velocityItemsPerSecond: 0, count: 1),
          0);
      expect(
          CoverFlowMath.snapTarget(
              offset: 0, velocityItemsPerSecond: 0, count: 0),
          0);
    });

    test('visible window is bounded at any queue size', () {
      expect(CoverFlowMath.visibleRange(0, 1), [0]);
      expect(CoverFlowMath.visibleRange(0.4, 2), [0, 1]);
      expect(CoverFlowMath.visibleRange(500, 1000).length, 9);
      expect(CoverFlowMath.visibleRange(999, 1000).last, 999);
      expect(CoverFlowMath.visibleRange(0, 0), isEmpty);
    });

    test('rubber band past both ends', () {
      expect(CoverFlowMath.rubberBanded(5, 10), 5);
      expect(CoverFlowMath.rubberBanded(-2, 10), inInclusiveRange(-2, 0));
      expect(CoverFlowMath.rubberBanded(11, 10), inInclusiveRange(9, 11));
    });
  });

  group('CoverFlowPage', () {
    late Store store;
    late PlayerCtl player;
    var playerDisposed = false;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      store = Store();
      playerDisposed = false;
      player = PlayerCtl(store);
      PlayerCtl.debugResolve = (s, _) async =>
          'https://example.invalid/${s.handle}.mp3';
      PlayerCtl.debugPlayerStage = (_, __) async {};
    });

    tearDown(() {
      if (!playerDisposed) player.dispose();
      PlayerCtl.debugResolve = null;
      PlayerCtl.debugPlayerStage = null;
    });

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      player.dispose();
      playerDisposed = true;
    }

    Widget app() => MaterialApp(
          home: CoverFlowPage(store: store, player: player),
        );

    testWidgets('empty queue shows the empty state', (tester) async {
      await tester.pumpWidget(app());
      expect(find.text('队列里还没有歌曲'), findsOneWidget);
      expect(find.text('Cover Flow'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('single cover centres on the playing song',
        (tester) async {
      await player.playQueue([song('a')], 0);
      await tester.pumpWidget(app());
      await tester.pump();
      expect(find.text('歌a'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('thousand-song queue builds only the window',
        (tester) async {
      final songs = [for (var i = 0; i < 1000; i++) song('$i')];
      await player.playQueue(songs, 500);
      await tester.pumpWidget(app());
      await tester.pump();
      // Nine covers plus their reflections, never a thousand.
      expect(find.byType(Cover), findsNWidgets(18));
      expect(find.text('歌500'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('dragging left settles on and plays the next cover',
        (tester) async {
      final songs = [song('a'), song('b'), song('c')];
      await player.playQueue(songs, 0);
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.drag(find.byType(CoverFlowPage), const Offset(-260, 0));
      await tester.pumpAndSettle();
      expect(player.current!.handle, isNot('a'));
      expect(find.text('歌${player.current!.handle}'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('external next moves the centre to match',
        (tester) async {
      final songs = [song('a'), song('b'), song('c')];
      await player.playQueue(songs, 0);
      await tester.pumpWidget(app());
      await tester.pump();
      await player.next();
      await tester.pumpAndSettle();
      expect(player.current!.handle, 'b');
      expect(find.text('歌b'), findsOneWidget);
      await finish(tester);
    });
  });
}
