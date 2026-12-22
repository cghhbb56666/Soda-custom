import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(String handle, {String artist = '歌手甲'}) => Song(
      name: '歌$handle',
      artist: artist,
      album: '专辑甲',
      durationMS: 180000,
      line: Line.one,
      handle: handle,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('events 4.0', () {
    test('all sixteen kinds exist with stable names', () {
      expect(SodaEventType.all, [
        'track_started',
        'track_completed',
        'track_skipped',
        'liked',
        'unliked',
        'disliked',
        'search_performed',
        'mood_selected',
        'recommendation_accepted',
        'recommendation_rejected',
        'playlist_created',
        'playlist_updated',
        'queue_changed',
        'download_completed',
        'artist_followed',
        'artist_unfollowed',
      ]);
    });

    test('recording is idempotent by event id', () {
      final data = Soda30Data.fresh();
      expect(
          data.recordEvent(SodaEventType.liked, song('a'), id: 'same'), isTrue);
      expect(data.recordEvent(SodaEventType.liked, song('a'), id: 'same'),
          isFalse);
      expect(data.events.length, 1);
    });

    test('following and unfollowing an artist are recorded', () async {
      await Soda30Data.instance.load();
      final store = Store();
      final artist =
          ArtistItem(id: 'ar1', name: '歌手甲', line: Line.one);
      final before = Soda30Data.instance.events.length;
      store.toggleFavoriteArtist(artist);
      store.toggleFavoriteArtist(artist);
      final added = Soda30Data.instance.events.skip(before).toList();
      expect(added.map((e) => e.type),
          [SodaEventType.artistFollowed, SodaEventType.artistUnfollowed]);
      expect(added.first.source, '歌手甲');
    });

    test('a finished download records download_completed', () async {
      final store = Store();
      final player = PlayerCtl(store);
      addTearDown(player.dispose);
      final dir = await Directory.systemTemp.createTemp('soda-dl-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/track.mp3')
        ..writeAsBytesSync(List.filled(64, 1));
      PlayerCtl.debugResolve = (s, _) async => file.path;
      addTearDown(() => PlayerCtl.debugResolve = null);
      final before = Soda30Data.instance.events.length;
      final path = await player.downloadSong(song('dl1'));
      expect(path, file.path);
      final added = Soda30Data.instance.events.skip(before).toList();
      expect(added.map((e) => e.type), [SodaEventType.downloadCompleted]);
    });
  });

  group('playback context and queue switching', () {
    test('playNext and appendQueue keep playback and record context',
        () async {
      final store = Store();
      final player = PlayerCtl(store);
      addTearDown(player.dispose);
      player.queue = [song('1'), song('2')];
      player.index = 0;
      player.playNext([song('3')], source: 'mood');
      expect(player.queue.map((s) => s.handle), ['1', '3', '2']);
      player.appendQueue([song('4'), song('2')], source: 'discovery');
      expect(player.queue.map((s) => s.handle), ['1', '3', '2', '4']);
      final queueEvents = Soda30Data.instance.events
          .where((e) => e.type == SodaEventType.queueChanged)
          .map((e) => e.source)
          .toList();
      expect(queueEvents, contains('play-next:mood:1'));
      expect(queueEvents, contains('append:discovery:1'));
    });

    test('play context survives save and restore', () async {
      final store = Store();
      final player = PlayerCtl(store);
      player.queue = [song('1')];
      player.index = 0;
      player.playContext = 'radio';
      await player.saveState();
      player.dispose();
      final restored = PlayerCtl(store);
      addTearDown(restored.dispose);
      await restored.restoreState();
      expect(restored.playContext, 'radio');
      expect(restored.current?.handle, '1');
    });
  });

  group('report periods 3.0', () {
    // 2026-12-21 is a Monday.
    final now = DateTime(2026, 12, 21, 12);
    PlayEvent at(String id, DateTime when,
            [String type = SodaEventType.trackStarted]) =>
        PlayEvent(id, when.millisecondsSinceEpoch, type: type);
    final played = {'one:a:歌a': song('a'), 'one:b:歌b': song('b', artist: '歌手乙')};
    final events = [
      at('one:a:歌a', DateTime(2026, 12, 21, 9)), // today
      at('one:a:歌a', DateTime(2026, 12, 20, 9)), // Sunday, last week
      at('one:b:歌b', DateTime(2026, 12, 2, 9)), // this month
      at('one:b:歌b', DateTime(2026, 3, 2, 9)), // this year
      at('one:b:歌b', DateTime(2025, 12, 21, 9)), // last year
      at('one:a:歌a', DateTime(2026, 12, 21, 10),
          SodaEventType.trackCompleted),
      at('one:b:歌b', DateTime(2026, 12, 21, 11),
          SodaEventType.trackSkipped),
    ];

    ReportPeriodStats stats(ReportPeriod period) => reportPeriodStats(
        events: events, playedSongs: played, period: period, now: now);

    test('day week month year boundaries are real', () {
      expect(stats(ReportPeriod.day).plays, 1);
      expect(stats(ReportPeriod.week).plays, 1);
      expect(stats(ReportPeriod.month).plays, 3);
      expect(stats(ReportPeriod.year).plays, 4);
      expect(stats(ReportPeriod.all).plays, 5);
    });

    test('completed, skipped and rankings come from the log', () {
      final day = stats(ReportPeriod.day);
      expect(day.completed, 1);
      expect(day.skipped, 1);
      expect(day.distinctSongs, 1);
      expect(day.topSongs.single.key.handle, 'a');
      final month = stats(ReportPeriod.month);
      expect(month.distinctArtists, 2);
      expect(month.topArtists.first.key, '歌手甲');
    });
  });

  group('premium state round trip', () {
    test('favourite moods, radio history and cover flow memory persist',
        () {
      final data = Soda30Data.fresh();
      data.toggleFavoriteMood('夜晚');
      data.addRadioHistory(const RadioHistoryEntry(
          kind: 'mood', label: '心情电台', seed: '夜晚', atMs: 123, mood: '夜晚'));
      data.addRadioHistory(const RadioHistoryEntry(
          kind: 'mood', label: '心情电台', seed: '夜晚', atMs: 456, mood: '夜晚'));
      expect(data.radioHistory.length, 1);
      expect(data.radioHistory.single.atMs, 456);
      data.rememberCoverFlow(category: 4, key: 'library:smart', position: 2);
      final restored = Soda30Data.fresh()..applyJson(data.toJson());
      expect(restored.favoriteMoods, {'夜晚'});
      expect(restored.radioHistory.single.label, '心情电台');
      expect(restored.coverFlowCategory, 4);
      expect(restored.coverFlowPositions['library:smart'], 2);
    });

    test('deleting memory records only touches the timed log', () {
      final data = Soda30Data.fresh();
      data.recordEvent(SodaEventType.trackStarted, song('a'));
      data.recordEvent(SodaEventType.trackStarted, song('b'));
      data.recordEvent(SodaEventType.liked, song('a'));
      final removed = data.deleteTimedRecordsFor({song('a').id});
      expect(removed, 2);
      expect(data.events.single.songId, song('b').id);
      expect(data.firstPlayedMs.containsKey(song('a').id), isFalse);
      expect(data.clearTimedRecords(), 1);
      expect(data.events, isEmpty);
    });

    test('backup merge migrates moods and radio history', () {
      final source = Store();
      final sourceData = Soda30Data.fresh()
        ..favoriteMoods.add('专注')
        ..radioHistory.add(const RadioHistoryEntry(
            kind: 'mine', label: '我的电台', seed: '', atMs: 99));
      final text = Backup30.exportJson(source, sourceData);
      final target = Store();
      final targetData = Soda30Data.fresh();
      Backup30.merge(text, target, targetData);
      expect(targetData.favoriteMoods, {'专注'});
      expect(targetData.radioHistory.single.label, '我的电台');
      // Merging again does not duplicate history.
      Backup30.merge(text, target, targetData);
      expect(targetData.radioHistory.length, 1);
    });
  });

  group('cover flow smart category 6.0', () {
    test('smart rules become library items evaluated live', () {
      final store = Store();
      store.liked.add(song('a'));
      store.playCounts[song('a').id] = 7;
      store.playedSongs[song('a').id] = song('a');
      final data = Soda30Data.instance;
      data.smartRules.add(const SmartRule(name: '常听', minPlays: 5));
      addTearDown(() =>
          data.smartRules.removeWhere((r) => r.name == '常听'));
      final items = soda60LibraryItems(store, CoverFlowLibraryCategory.smart);
      expect(items.single.title, '常听');
      expect(items.single.badge, '智能歌单');
      expect(items.single.songs?.single.handle, 'a');
      expect(CoverFlowLibraryCategory.smart.label, '智能歌单');
    });
  });

  group('pages', () {
    testWidgets('mood list shows favourites and history', (tester) async {
      final data = Soda30Data.instance;
      data.favoriteMoods.add('夜晚');
      data.recordEvent(SodaEventType.moodSelected, null, source: '专注');
      addTearDown(() {
        data.favoriteMoods.remove('夜晚');
        data.events.removeWhere((e) =>
            e.type == SodaEventType.moodSelected && e.source == '专注');
      });
      final store = Store();
      final player = PlayerCtl(store);
      addTearDown(player.dispose);
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          MaterialApp(home: MoodPage(store: store, player: player)));
      await tester.pump();
      expect(find.text('收藏的心情'), findsOneWidget);
      expect(find.text('最近选过'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('report has period tabs and image actions', (tester) async {
      final store = Store();
      final player = PlayerCtl(store);
      addTearDown(player.dispose);
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          MaterialApp(home: ReportPage(store: store, player: player)));
      await tester.pump();
      for (final label in ['今日', '本周', '本月', '今年', '累计']) {
        expect(find.text(label), findsWidgets);
      }
      expect(find.text('保存图片'), findsOneWidget);
      expect(find.text('分享图片'), findsOneWidget);
      await tester.tap(find.text('本周').first);
      await tester.pump();
      expect(find.textContaining('带时间的播放记录'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('memories page has privacy controls and detail',
        (tester) async {
      final store = Store();
      final s = song('mem1');
      store.playedSongs[s.id] = s;
      store.playCounts[s.id] = 3;
      final data = Soda30Data.instance;
      data.recordEvent(SodaEventType.trackStarted, s);
      addTearDown(() =>
          data.events.removeWhere((e) => e.songId == s.id));
      final player = PlayerCtl(store);
      addTearDown(player.dispose);
      await tester.pumpWidget(
          MaterialApp(home: MemoriesPage(store: store, player: player)));
      await tester.pump();
      expect(find.text('隐私'), findsOneWidget);
      expect(find.text('清除带时间记录'), findsOneWidget);
      await tester.tap(find.text('最近一周'));
      await tester.pumpAndSettle();
      expect(find.text('删除这个回忆的记录'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
