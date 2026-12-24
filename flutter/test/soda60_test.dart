import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(
  String handle, {
  String name = '歌',
  String artist = '歌手',
  String album = '',
  int durationMS = 180000,
}) =>
    Song(
      name: '$name$handle',
      artist: artist,
      album: album,
      durationMS: durationMS,
      line: Line.one,
      handle: handle,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('soda60FilterSortSongs', () {
    final songs = [
      song('1', name: 'b', artist: '歌手二', album: '专辑甲', durationMS: 300000),
      song('2', name: 'a', artist: '歌手一', album: '专辑乙', durationMS: 120000),
      song('3', name: 'c', artist: '歌手二', album: '专辑甲', durationMS: 200000),
    ];

    test('search matches name, artist and album', () {
      expect(
          soda60FilterSortSongs(songs, query: '歌手二').map((s) => s.handle),
          ['1', '3']);
      expect(soda60FilterSortSongs(songs, query: '专辑甲').length, 2);
      expect(soda60FilterSortSongs(songs, query: '不存在'), isEmpty);
      expect(soda60FilterSortSongs(songs, query: '  ').length, 3);
    });

    test('sorts are stable and never mutate the input', () {
      final byTitle = soda60FilterSortSongs(songs, sort: SodaSongSort.title);
      expect(byTitle.map((s) => s.handle), ['2', '1', '3']);
      final byArtist =
          soda60FilterSortSongs(songs, sort: SodaSongSort.artist);
      expect(byArtist.map((s) => s.handle), ['2', '1', '3']);
      final byDuration =
          soda60FilterSortSongs(songs, sort: SodaSongSort.duration);
      expect(byDuration.map((s) => s.handle), ['2', '3', '1']);
      expect(songs.map((s) => s.handle), ['1', '2', '3']);
    });

    test('meta text counts songs and minutes', () {
      expect(soda60SongsMeta(const []), '0 首歌曲');
      expect(soda60SongsMeta(songs), contains('3 首歌曲'));
      expect(soda60SongsMeta(songs), contains('分钟'));
    });

    test('album groups keep their songs in order', () {
      final groups = soda60AlbumGroups(songs);
      expect(groups.map((g) => g.title), ['专辑甲', '专辑乙']);
      expect(groups.first.songs!.map((s) => s.handle), ['1', '3']);
    });
  });

  group('favourites persistence', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('toggle, save and reload keeps all three kinds', () async {
      final store = Store();
      expect(
          store.toggleFavoriteArtist(
              ArtistItem(id: 'ar1', name: '歌手一', line: Line.one)),
          isTrue);
      expect(
          store.toggleFavoriteAlbum(AlbumItem(
              id: 'al1', name: '专辑一', artist: '歌手一', line: Line.one)),
          isTrue);
      expect(
          store.toggleFavoritePlaylist(
              PlaylistItem(id: 'pl1', name: '歌单一', count: 3, line: Line.one)),
          isTrue);
      await store.save();

      final reloaded = Store();
      await reloaded.load();
      expect(reloaded.favoriteArtists.single.name, '歌手一');
      expect(reloaded.favoriteAlbums.single.name, '专辑一');
      expect(reloaded.favoritePlaylists.single.name, '歌单一');

      expect(
          reloaded.toggleFavoriteAlbum(reloaded.favoriteAlbums.single),
          isFalse);
      expect(reloaded.favoriteAlbums, isEmpty);
    });

    test('backup export and merge carry favourites', () {
      final source = Store()
        ..favoriteAlbums.add(AlbumItem(
            id: 'al1', name: '专辑一', artist: '歌手一', line: Line.one))
        ..favoriteArtists
            .add(ArtistItem(id: 'ar1', name: '歌手一', line: Line.one));
      final text = Backup30.exportJson(source, Soda30Data.fresh());
      final target = Store();
      Backup30.merge(text, target, Soda30Data.fresh());
      expect(target.favoriteAlbums.single.id, 'al1');
      expect(target.favoriteArtists.single.id, 'ar1');
      // Merging again does not duplicate.
      Backup30.merge(text, target, Soda30Data.fresh());
      expect(target.favoriteAlbums.length, 1);
    });
  });

  group('detail pages', () {
    late Store store;
    late PlayerCtl player;
    var disposed = false;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      store = Store()..offline = true;
      disposed = false;
      player = PlayerCtl(store);
      PlayerCtl.debugResolve = (s, _) async =>
          'https://example.invalid/${s.handle}.mp3';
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

    testWidgets('local playlist: hero, search, sort, play filtered',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final playlist = Playlist(id: 'p1', name: '我的歌单', songs: [
        song('1', name: 'b', artist: '歌手二'),
        song('2', name: 'a', artist: '歌手一'),
        song('3', name: 'c', artist: '歌手一'),
      ]);
      store.playlists.add(playlist);
      await tester.pumpWidget(MaterialApp(
        home: SodaDetailPage.localPlaylist(
            store: store, player: player, playlist: playlist),
      ));
      await tester.pump();
      expect(find.text('播放全部'), findsOneWidget);
      expect(find.text('随机播放'), findsOneWidget);
      expect(find.text('歌单歌曲'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.enterText(find.byType(TextField), '歌手一');
      await tester.pump();
      expect(find.text('a2'), findsOneWidget);
      expect(find.text('b1'), findsNothing);
      expect(find.textContaining('找到 2 首'), findsOneWidget);

      await tester.tap(find.text('a2'));
      await tester.pump();
      expect(player.queue.map((s) => s.handle), ['2', '3']);
      expect(player.current!.handle, '2');

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      await player.pauseByUser();
      await tester.pump();
      await tester.tap(find.text('默认顺序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('歌名').last);
      await tester.pumpAndSettle();
      final titles = tester
          .widgetList<SongRow>(find.byType(SongRow))
          .map((row) => row.song.handle)
          .toList();
      expect(titles.first, '2');
      // Sorting the view never reorders the stored playlist.
      expect(playlist.songs.map((s) => s.handle), ['1', '2', '3']);
      await finish(tester);
    });

    testWidgets('album detail favourite toggles into the store',
        (tester) async {
      final album = AlbumItem(
          id: 'al1', name: '专辑一', artist: '歌手一', line: Line.one);
      await tester.pumpWidget(MaterialApp(
        home: SodaDetailPage(
          store: store,
          player: player,
          title: album.name,
          subtitle: album.artist,
          kind: SodaDetailKind.album,
          album: album,
          initialSongs: [song('1', album: '专辑一')],
        ),
      ));
      await tester.pump();
      expect(find.text('收藏'), findsOneWidget);
      await tester.tap(find.text('收藏'));
      await tester.pump();
      expect(store.isFavoriteAlbum(album), isTrue);
      expect(find.text('已收藏'), findsOneWidget);
      await tester.tap(find.text('已收藏'));
      await tester.pump();
      expect(store.isFavoriteAlbum(album), isFalse);
      await finish(tester);
    });

    testWidgets('album hero shows year and kind, share needs no payload',
        (tester) async {
      final album = AlbumItem(
          id: 'al1',
          name: '专辑一',
          artist: '歌手一',
          line: Line.one,
          year: 2024);
      await tester.pumpWidget(MaterialApp(
        home: SodaDetailPage(
          store: store,
          player: player,
          title: album.name,
          subtitle: album.artist,
          kind: SodaDetailKind.album,
          album: album,
          initialSongs: [song('1', album: '专辑一')],
        ),
      ));
      await tester.pump();
      expect(find.text('2024 年'), findsOneWidget);
      expect(find.text('专辑'), findsWidgets);
      // Tapping the full-bleed hero artwork plays the collection.
      await tester
          .tap(find.byKey(const ValueKey('soda-detail-hero-artwork')));
      await tester.pump();
      expect(player.current!.handle, '1');
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets(
        'artist detail: all-songs entry inside hot section, '
        'before the shelves, expands and collapses', (tester) async {
      tester.view.devicePixelRatio = 1;
      // Tall enough that hero, hot list, toggle and shelves are
      // all built at once, so their order can be compared by
      // position instead of by scrolling.
      tester.view.physicalSize = const Size(1200, 2600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final artist =
          ArtistItem(id: 'ar1', name: '歌手一', line: Line.one);
      final songs = [
        for (var i = 0; i < 12; i++)
          song('$i', artist: '歌手一', album: i.isEven ? '专辑甲' : '专辑乙'),
      ];
      await tester.pumpWidget(MaterialApp(
        home: SodaDetailPage(
          store: store,
          player: player,
          title: artist.name,
          subtitle: '歌手',
          kind: SodaDetailKind.artist,
          artist: artist,
          initialSongs: songs,
          relatedLoader: () async => SodaRelated(
            albums: [
              AlbumItem(
                  id: 'al8',
                  name: '旧专辑名',
                  artist: '歌手一',
                  line: Line.one,
                  trackCount: 10,
                  publishTime: 1000000000000),
              AlbumItem(
                  id: 'al9',
                  name: '最新专辑名',
                  artist: '歌手一',
                  line: Line.one,
                  trackCount: 30,
                  publishTime: 1800000000000),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.text('歌曲排行'), findsOneWidget);
      expect(find.text('热门单曲'), findsNothing);
      // Latest-album card sits between hero and ranking.
      expect(
          find.byKey(const ValueKey('soda-artist-latest-album')),
          findsOneWidget);
      expect(find.text('最新专辑名'), findsWidgets);
      expect(find.text('30 首歌曲'), findsOneWidget);
      expect(
          tester
              .getCenter(
                  find.byKey(const ValueKey('soda-artist-latest-album')))
              .dy,
          lessThan(tester
              .getCenter(
                  find.byKey(const ValueKey('soda-artist-ranking-header')))
              .dy));
      // Collapsed: only the hot ten, the eleventh song is not
      // in the list yet, and there is no bottom expand button.
      expect(find.byType(SongRow), findsNWidgets(10));
      expect(find.text('歌10'), findsNothing);
      expect(find.text('展开全部 12 首'), findsNothing);
      // The all-songs entry sits right under the hot list,
      // above the album shelf — not below every shelf.
      final toggle =
          find.byKey(const ValueKey('soda-artist-all-songs-toggle'));
      expect(toggle, findsOneWidget);
      expect(find.text('全部歌曲 · 共 12 首'), findsOneWidget);
      final toggleY = tester.getCenter(toggle).dy;
      final lastHotY = tester.getCenter(find.byType(SongRow).last).dy;
      final shelfY = tester.getCenter(find.text('专辑').first).dy;
      expect(toggleY, greaterThan(lastHotY));
      expect(toggleY, lessThan(shelfY));
      expect(find.text('旧专辑名'), findsOneWidget);
      // Tapping it opens every song on its own page.
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('全部歌曲'), findsWidgets);
      expect(find.byType(SongRow), findsNWidgets(12));
      expect(find.text('歌10'), findsOneWidget);
      expect(find.text('歌11'), findsOneWidget);
      // Back on the artist page it is the hot ten again.
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SongRow), findsNWidgets(10));
      expect(find.text('歌10'), findsNothing);
      expect(find.text('全部歌曲 · 共 12 首'), findsOneWidget);
      expect(find.text('相似歌手'), findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('playlist detail: every song shown, no all-songs toggle',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 2600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(MaterialApp(
        home: SodaDetailPage(
          store: store,
          player: player,
          title: '一张歌单',
          subtitle: '歌单',
          kind: SodaDetailKind.playlist,
          initialSongs: [for (var i = 0; i < 12; i++) song('$i')],
        ),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.text('歌单歌曲'), findsOneWidget);
      expect(find.byType(SongRow), findsNWidgets(12));
      expect(find.byKey(const ValueKey('soda-artist-all-songs-toggle')),
          findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('deleting a local playlist asks first', (tester) async {
      final playlist =
          Playlist(id: 'p1', name: '要删的歌单', songs: [song('1')]);
      store.playlists.add(playlist);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => SodaDetailPage.localPlaylist(
                            store: store,
                            player: player,
                            playlist: playlist))),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除歌单').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('删除歌单「要删的歌单」'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(store.playlists.length, 1);

      await tester.tap(find.text('删除歌单').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();
      expect(store.playlists, isEmpty);
      expect(find.text('打开'), findsOneWidget);
      await finish(tester);
    });
  });

  group('player, mini player and shell keys', () {
    late Store store;
    late PlayerCtl player;
    var disposed = false;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      store = Store()..onboarded = true;
      disposed = false;
      player = PlayerCtl(store);
      PlayerCtl.debugResolve = (s, _) async =>
          'https://example.invalid/${s.handle}.mp3';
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

    testWidgets('mini player swipe goes next and previous', (tester) async {
      await player.playQueue([song('a'), song('b'), song('c')], 0);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedBuilder(
              animation: player,
              builder: (context, _) =>
                  MiniPlayer(store: store, player: player),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.fling(find.text('歌a'), const Offset(-320, 0), 1200);
      await tester.pump(const Duration(milliseconds: 600));
      expect(player.current!.handle, 'b');
      await tester.fling(find.text('歌b'), const Offset(320, 0), 1200);
      await tester.pump(const Duration(milliseconds: 600));
      expect(player.current!.handle, 'a');
      await finish(tester);
    });

    testWidgets('player L toggles lyrics, Escape closes lyrics first',
        (tester) async {
      await player.playQueue([song('a')], 0);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        fullscreenDialog: true,
                        builder: (_) =>
                            PlayerPage(store: store, player: player))),
                child: const Text('打开播放页'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开播放页'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(find.byType(SodaDynamicBackdrop), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();
      expect(find.byType(LyricsView), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(LyricsView), findsNothing);
      expect(find.byType(PlayerPage), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      await finish(tester);
    });

  });
}
