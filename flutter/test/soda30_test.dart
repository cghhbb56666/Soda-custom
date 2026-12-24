import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(
  String handle, {
  String name = '歌',
  String artist = '歌手甲',
  String album = '',
  String? cover,
  int durationMS = 240000,
  Line line = Line.one,
}) =>
    Song(
      name: '$name$handle',
      artist: artist,
      album: album,
      cover: cover,
      durationMS: durationMS,
      line: line,
      handle: handle,
    );

Store storeWith(List<Song> played, Map<String, int> counts) {
  final store = Store();
  for (final s in played) {
    store.playedSongs[s.id] = s;
  }
  store.playCounts.addAll(counts);
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('dedupe', () {
    test('drops exact repeats and same title+artist on another line', () {
      final a = song('1');
      final sameOtherLine = song('9', name: '歌1', line: Line.two)
        ..name = a.name;
      final other = song('2');
      final out = soda30Dedupe([a, a, sameOtherLine, other]);
      expect(out.map((s) => s.id), [a.id, other.id]);
    });

    test('excludeIds and empty names are dropped', () {
      final a = song('1');
      final blank = song('2')..name = ' ';
      expect(soda30Dedupe([a, blank], excludeIds: {a.id}), isEmpty);
    });

    test('daily order is stable per day and changes across days', () {
      final songs = [for (var i = 0; i < 20; i++) song('$i')];
      final day1 = soda30DailyOrder(songs, '2026-12-21');
      final day1Again = soda30DailyOrder(songs, '2026-12-21');
      final day2 = soda30DailyOrder(songs, '2026-12-22');
      expect(day1.map((s) => s.id), day1Again.map((s) => s.id));
      expect(day1.map((s) => s.id), isNot(day2.map((s) => s.id)));
      expect(day1.length, 20);
    });
  });

  group('negative feedback', () {
    test('disliked song and artist are filtered from discovery', () {
      final liked1 = song('1');
      final store = storeWith([liked1], {liked1.id: 10});
      store.liked.add(liked1);
      final data = Soda30Data.fresh();
      final bad = song('2');
      final badArtist = song('3', artist: '歌手乙');
      final good = song('4');
      data.dislike(bad);
      data.dislike(badArtist, artistToo: true);
      final alsoBadArtist = song('5', artist: '歌手乙');
      final picks = DiscoveryEngine.rank(
        candidates: [bad, alsoBadArtist, good],
        store: store,
        data: data,
      );
      expect(picks.map((p) => p.song.id), [good.id]);
    });

    test('dislikes persist through json round trip', () {
      final data = Soda30Data.fresh();
      data.dislike(song('1'), artistToo: true);
      final restored = Soda30Data.fresh()
        ..applyJson(jsonDecode(jsonEncode(data.toJson())));
      expect(restored.isDisliked(song('1')), isTrue);
      expect(restored.isDisliked(song('2')), isTrue);
      restored.clearDislikes();
      expect(restored.isDisliked(song('1')), isFalse);
    });

    test('rank gives honest reasons and cold-only skips played', () {
      final played = song('1');
      final store = storeWith([played], {played.id: 8});
      final data = Soda30Data.fresh();
      final freshSameArtist = song('2');
      final cold = DiscoveryEngine.rank(
        candidates: [played, freshSameArtist],
        store: store,
        data: data,
        coldOnly: true,
      );
      expect(cold.single.song.id, freshSameArtist.id);
      expect(cold.single.reason, contains('常听'));
    });

    test('similar excludes the seed and prefers same artist', () {
      final seed = song('1', album: '专辑一');
      final sameArtist = song('2');
      final other = song('3', artist: '歌手乙');
      final picks = DiscoveryEngine.similar(
        seed: seed,
        candidates: [seed, other, sameArtist],
        data: Soda30Data.fresh(),
      );
      expect(picks.first.song.id, sameArtist.id);
      expect(picks.map((p) => p.song.id), isNot(contains(seed.id)));
    });
  });

  group('smart library', () {
    test('rule evaluation is dynamic against current library', () {
      final a = song('1');
      final b = song('2', artist: '歌手乙');
      final store = storeWith([a, b], {a.id: 6, b.id: 1});
      store.liked.add(a);
      const rule = SmartRule(name: '常听', minPlays: 5, likedOnly: true);
      expect(SmartLibraryEngine.evaluateRule(rule, store).map((s) => s.id),
          [a.id]);
      store.playCounts[b.id] = 9;
      store.liked.add(b);
      expect(SmartLibraryEngine.evaluateRule(rule, store).length, 2);
    });

    test('duplicates and missing cover are detected', () {
      final a = song('1');
      final dup = song('9', line: Line.two)..name = a.name;
      final noCover = song('2');
      final withCover = song('3', cover: 'https://example.com/c.jpg');
      final all = [a, dup, noCover, withCover];
      expect(SmartLibraryEngine.duplicates(all).length, 1);
      expect(SmartLibraryEngine.missingCover(all).length, 3);
    });

    test('filter and sort by plays', () {
      final a = song('1');
      final b = song('2', artist: '歌手乙');
      final store = storeWith([a, b], {a.id: 2, b.id: 7});
      final out = SmartLibraryEngine.filterSort([a, b],
          store: store, sort: LibrarySort.plays);
      expect(out.first.id, b.id);
      final filtered =
          SmartLibraryEngine.filterSort([a, b], store: store, query: '歌手乙');
      expect(filtered.single.id, b.id);
    });

    test('group by artist and album', () {
      final a = song('1', album: '专辑一');
      final b = song('2', artist: '歌手乙');
      expect(SmartLibraryEngine.groupByArtist([a, b]).keys,
          containsAll(['歌手甲', '歌手乙']));
      expect(SmartLibraryEngine.groupByAlbum([a, b])['未知专辑']!.single.id, b.id);
    });
  });

  group('DNA and memories', () {
    test('DNA computes shares from real counts', () {
      final a = song('1');
      final b = song('2', artist: '歌手乙');
      final store = storeWith([a, b], {a.id: 9, b.id: 1});
      store.liked.add(a);
      final dna = DnaProfile.compute(store, Soda30Data.fresh());
      expect(dna.totalPlays, 10);
      expect(dna.topArtists.first.key, '歌手甲');
      expect(dna.topShare, closeTo(0.9, 0.001));
      expect(dna.exploreRate, closeTo(0.5, 0.001));
      expect(dna.traits.join(), contains('专一型'));
    });

    test('DNA with no plays has no invented profile', () {
      final dna = DnaProfile.compute(Store(), Soda30Data.fresh());
      expect(dna.hasData, isFalse);
      expect(dna.activeHour, -1);
    });

    test('memories use timed events only', () {
      final a = song('1');
      final b = song('2', artist: '歌手乙');
      final store = storeWith([a, b], {a.id: 5, b.id: 3});
      final data = Soda30Data.fresh();
      final now = DateTime(2026, 12, 21, 12);
      data.recordPlayEvent(a, at: now.subtract(const Duration(days: 2)));
      data.recordPlayEvent(a, at: DateTime(2025, 12, 21, 10));
      final shelves = MemoriesEngine.shelves(store, data, now);
      final titles = shelves.map((s) => s.title).toList();
      expect(titles, contains('最近一周'));
      expect(titles, contains('往年今日'));
      expect(titles, contains('久未播放'));
    });

    test('insights trend compares timed windows', () {
      final a = song('1');
      final store = storeWith([a], {a.id: 4});
      final data = Soda30Data.fresh();
      final now = DateTime(2026, 12, 21, 20);
      for (var i = 0; i < 3; i++) {
        data.recordPlayEvent(a, at: now.subtract(Duration(days: i)));
      }
      data.recordPlayEvent(a, at: now.subtract(const Duration(days: 10)));
      final report = InsightEngine.compute(store, data, now);
      expect(report.last7, 3);
      expect(report.prev7, 1);
      expect(report.trendRatio, closeTo(2.0, 0.001));
      expect(report.hourBuckets[3], 4);
    });
  });

  group('backup', () {
    test('export preview validates checksum and merge adds only new', () {
      final a = song('1');
      final source = storeWith([a], {a.id: 3});
      source.liked.add(a);
      source.playlists.add(Playlist(id: 'p1', name: '我的歌单', songs: [a]));
      final data = Soda30Data.fresh()..dislike(song('9'));
      final text = Backup30.exportJson(source, data);

      final target = Store();
      final preview = Backup30.preview(text, target);
      expect(preview.ok, isTrue);
      expect(preview.checksumOk, isTrue);
      expect(preview.newLiked, 1);
      expect(preview.newPlaylists, 1);

      final targetData = Soda30Data.fresh();
      Backup30.merge(text, target, targetData);
      expect(target.liked.single.id, a.id);
      expect(target.playlists.single.songs.single.id, a.id);
      expect(target.playCounts[a.id], 3);
      expect(targetData.dislikedIds, contains(song('9').id));

      // Merging again adds nothing.
      final again = Backup30.preview(text, target);
      expect(again.newLiked, 0);
      expect(again.newPlaylists, 0);
    });

    test('tampered or foreign files fail validation', () {
      final a = song('1');
      final source = Store()..liked.add(a);
      final text = Backup30.exportJson(source, Soda30Data.fresh());
      final tampered = text.replaceFirst('歌1', '改掉');
      final preview = Backup30.preview(tampered, Store());
      expect(preview.ok, isFalse);
      expect(preview.checksumOk, isFalse);

      expect(Backup30.preview('{"hello":1}', Store()).ok, isFalse);
      expect(Backup30.preview('not json', Store()).ok, isFalse);
    });

    test('eq preset codec round trips and rejects junk', () {
      const preset = CustomEqPreset('我的预设', [3, 1, 0, -1, 2]);
      final decoded = EqPresetCodec.decode(EqPresetCodec.encode(preset));
      expect(decoded!.name, '我的预设');
      expect(decoded.gains, [3, 1, 0, -1, 2]);
      expect(EqPresetCodec.decode('{}'), isNull);
      expect(EqPresetCodec.decode('junk'), isNull);
    });
  });

  group('radio window', () {
    test('window is finite, refill skips played and known', () {
      final session = RadioSession(windowSize: 5, refillBelow: 2);
      final songs = [for (var i = 0; i < 12; i++) song('$i')];
      session.start(songs, currentQueue: [song('old')], currentIndex: 0);
      expect(session.window.length, 5);
      expect(session.needsRefill(0), isFalse);
      expect(session.needsRefill(3), isTrue);
      session.markPlayed(songs[0]);
      final added = session.refill(songs);
      expect(added, greaterThan(0));
      final ids = session.window.map((s) => s.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('exit restores previous queue, dislike removes', () {
      final session = RadioSession();
      final old = [song('a'), song('b')];
      session.start([song('1'), song('2')], currentQueue: old, currentIndex: 1);
      expect(session.remove(song('1')), isTrue);
      expect(session.window.length, 1);
      final restore = session.exitRestore();
      expect(restore!.$1.map((s) => s.id), old.map((s) => s.id));
      expect(restore.$2, 1);
      expect(session.active, isFalse);
    });

    test('regenerate keeps current song first', () {
      final session = RadioSession();
      final current = song('1');
      session.start([current, song('2')],
          currentQueue: const [], currentIndex: -1);
      session.regenerate([song('3'), song('4')], keepCurrent: current);
      expect(session.window.first.id, current.id);
      expect(session.exitRestore(), isNull);
    });
  });

  group('visualizer math', () {
    test('paused means silence, playing moves with position', () {
      final paused = VisualizerMath.targetLevels(
        positionSeconds: 30,
        playing: false,
        lyricProgress: 0.5,
        singing: true,
        volume: 1,
        speed: 1,
        eqGains: const [0, 0, 0, 0, 0],
      );
      expect(paused.every((v) => v == 0), isTrue);
      final a = VisualizerMath.targetLevels(
        positionSeconds: 30,
        playing: true,
        lyricProgress: 0.5,
        singing: true,
        volume: 1,
        speed: 1,
        eqGains: const [0, 0, 0, 0, 0],
      );
      final b = VisualizerMath.targetLevels(
        positionSeconds: 31,
        playing: true,
        lyricProgress: 0.5,
        singing: true,
        volume: 1,
        speed: 1,
        eqGains: const [0, 0, 0, 0, 0],
      );
      expect(a, isNot(b));
      expect(a.every((v) => v >= 0 && v <= 1), isTrue);
    });

    test('singing is livelier than gaps, EQ shapes bands', () {
      List<double> levels(bool singing, List<double> eq) =>
          VisualizerMath.targetLevels(
            positionSeconds: 12,
            playing: true,
            lyricProgress: 0.5,
            singing: singing,
            volume: 1,
            speed: 1,
            eqGains: eq,
          );
      double mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;
      expect(mean(levels(true, const [0, 0, 0, 0, 0])),
          greaterThan(mean(levels(false, const [0, 0, 0, 0, 0]))));
      expect(mean(levels(true, const [12, 12, 12, 12, 12])),
          greaterThan(mean(levels(true, const [0, 0, 0, 0, 0]))));
    });

    test('smoothing attacks fast, releases gently, converges', () {
      var levels = List.filled(VisualizerMath.bandCount, 0.0);
      final target = List.filled(VisualizerMath.bandCount, 1.0);
      levels = VisualizerMath.smooth(levels, target, 1 / 60);
      final afterOneFrame = levels.first;
      expect(afterOneFrame, greaterThan(0.15));
      expect(afterOneFrame, lessThan(1));
      for (var i = 0; i < 120; i++) {
        levels = VisualizerMath.smooth(levels, target, 1 / 60);
      }
      expect(levels.first, closeTo(1, 0.01));
      final released =
          VisualizerMath.smooth(levels, List.filled(levels.length, 0), 1 / 60);
      expect(released.first, greaterThan(0.85));
    });
  });

  group('pages', () {
    testWidgets('hub lists every 3.0 entry', (tester) async {
      final store = Store();
      final player = PlayerCtl(store);
      await tester.pumpWidget(
        MaterialApp(home: Soda30HubPage(store: store, player: player)),
      );
      await tester.pump();
      expect(find.text('智能发现'), findsOneWidget);
      expect(find.text('电台'), findsOneWidget);
      expect(find.text('心情'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('备份增强'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('备份增强'), findsOneWidget);
      player.dispose();
    });

    testWidgets('Soda home reuses entry section and remaining pages',
        (tester) async {
      final store = Store();
      final player = PlayerCtl(store);
      await tester.pumpWidget(
        MaterialApp(
            home: Scaffold(body: SodaHomePage(store: store, player: player))),
      );
      await tester.pump();
      expect(find.text('发现属于你的音乐'), findsOneWidget);
      expect(find.byType(Soda30EntrySection), findsOneWidget);
      expect(find.text('快速开始'), findsOneWidget);
      expect(find.text('Soda Now'), findsOneWidget);
      expect(find.text('智能发现'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('备份增强'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('备份增强'), findsOneWidget);
      // Let entrance animations finish so no timer outlives the test.
      await tester.pump(const Duration(milliseconds: 600));
      player.dispose();
    });

    testWidgets('mood page shows eight cards', (tester) async {
      final store = Store();
      final player = PlayerCtl(store);
      await tester.pumpWidget(
        MaterialApp(home: MoodPage(store: store, player: player)),
      );
      await tester.pump();
      for (final mood in soda30Moods) {
        expect(find.text(mood.name), findsOneWidget);
      }
      player.dispose();
    });

    testWidgets('visualizer shows honest preview note and six effects',
        (tester) async {
      final store = Store();
      final player = PlayerCtl(store);
      await tester.pumpWidget(
        MaterialApp(home: VisualizerPage(store: store, player: player)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      for (final effect in VisualizerEffect.values) {
        expect(find.text(effect.label), findsOneWidget);
      }
      await tester.scrollUntilVisible(find.textContaining('不是实时频谱'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('不是实时频谱'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      player.dispose();
    });
  });
}
