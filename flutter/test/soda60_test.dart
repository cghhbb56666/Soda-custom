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

  group('library cover flow items', () {
    test('categories read favourites, playlists and recent albums', () {
      final store = Store()
        ..favoriteAlbums.add(AlbumItem(
            id: 'a1', name: '收藏的专辑', artist: '歌手一', line: Line.one))
        ..favoritePlaylists.add(PlaylistItem(
            id: 'p1', name: '收藏的歌单', count: 9, line: Line.one))
        ..playlists.add(Playlist(
            id: 'local1', name: '我的歌单', songs: [song('1', album: '专辑甲')]))
        ..recent.addAll([
          song('1', album: '专辑甲'),
          song('2', album: '专辑甲'),
          song('3', album: '专辑乙'),
        ]);

      final albums =
          soda60LibraryItems(store, CoverFlowLibraryCategory.albums);
      expect(albums.single.title, '收藏的专辑');
      expect(albums.single.album!.id, 'a1');

      final playlists =
          soda60LibraryItems(store, CoverFlowLibraryCategory.playlists);
      expect(playlists.map((i) => i.title), ['收藏的歌单', '我的歌单']);
      expect(playlists.last.localPlaylist!.id, 'local1');

      final recent =
          soda60LibraryItems(store, CoverFlowLibraryCategory.recent);
      expect(recent.map((i) => i.title), ['专辑甲', '专辑乙']);
      expect(recent.first.songs!.length, 2);
      expect(recent.first.subtitle, contains('最近听过 2 首'));
    });

    test('empty categories stay empty, nothing is invented', () {
      final store = Store();
      for (final category in CoverFlowLibraryCategory.values) {
        expect(soda60LibraryItems(store, category), isEmpty);
        expect(category.emptyTitle, isNotEmpty);
      }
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

    testWidgets('artist detail: hot ten, album shelf, similar artists',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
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
                  id: 'al9', name: '相关专辑名', artist: '歌手一', line: Line.one),
            ],
            artists: [
              ArtistItem(id: 'ar2', name: '相似的歌手', line: Line.one),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.text('热门歌曲'), findsOneWidget);
      expect(find.byType(SongRow), findsWidgets);
      await tester.scrollUntilVisible(find.text('展开全部 12 首'), 200,
          scrollable: find
              .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable))
              .first);
      await tester.pump();
      await tester.tap(find.text('展开全部 12 首'));
      await tester.pump();
      expect(find.text('展开全部 12 首'), findsNothing);
      await tester.drag(
          find.byType(CustomScrollView), const Offset(0, -1400));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('专辑'), findsWidgets);
      expect(find.text('相关专辑名'), findsOneWidget);
      expect(find.text('相似歌手'), findsOneWidget);
      expect(find.text('相似的歌手'), findsOneWidget);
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

  group('cover flow library mode', () {
    late Store store;
    late PlayerCtl player;
    var disposed = false;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      // Cover Flow remembers category/position in the shared
      // premium state; each test starts from a clean memory.
      Soda30Data.instance.coverFlowCategory = 0;
      Soda30Data.instance.coverFlowPositions.clear();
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

    testWidgets('categories switch and centre opens the detail',
        (tester) async {
      store.favoriteAlbums.addAll([
        AlbumItem(id: 'a1', name: '专辑甲', artist: '歌手一', line: Line.one),
        AlbumItem(id: 'a2', name: '专辑乙', artist: '歌手二', line: Line.one),
      ]);
      store.playlists.add(
          Playlist(id: 'p1', name: '本地歌单', songs: [song('1')]));
      store.recent.add(song('9', album: '最近专辑'));
      await tester.pumpWidget(MaterialApp(
        home: CoverFlowPage(
          store: store,
          player: player,
          initialMode: CoverFlowMode.library,
        ),
      ));
      await tester.pump();
      expect(find.text('队列'), findsOneWidget);
      expect(find.text('音乐库'), findsOneWidget);
      expect(find.text('收藏专辑'), findsOneWidget);
      expect(find.text('专辑甲'), findsOneWidget);
      expect(find.text('打开详情'), findsOneWidget);

      await tester.tap(find.text('收藏歌单'));
      await tester.pumpAndSettle();
      expect(find.text('本地歌单'), findsOneWidget);

      await tester.tap(find.text('打开详情'));
      await tester.pumpAndSettle();
      expect(find.byType(SodaDetailPage), findsOneWidget);
      expect(find.text('播放全部'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('最近'));
      await tester.pumpAndSettle();
      expect(find.text('最近专辑'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('empty library category explains how to fill it',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: CoverFlowPage(
          store: store,
          player: player,
          initialMode: CoverFlowMode.library,
        ),
      ));
      await tester.pump();
      expect(find.text('还没有收藏专辑'), findsOneWidget);
      expect(find.textContaining('打开详情点「收藏」'), findsOneWidget);
      // Queue segment still reachable from the empty library.
      await tester.tap(find.text('队列'));
      await tester.pump();
      expect(find.text('队列里还没有歌曲'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('library browsing never starts playback by itself',
        (tester) async {
      store.favoriteAlbums.addAll([
        for (var i = 0; i < 3; i++)
          AlbumItem(id: 'a$i', name: '专辑$i', artist: '歌手', line: Line.one),
      ]);
      await tester.pumpWidget(MaterialApp(
        home: CoverFlowPage(
          store: store,
          player: player,
          initialMode: CoverFlowMode.library,
        ),
      ));
      await tester.pump();
      await tester.drag(find.byType(CoverFlowPage), const Offset(-260, 0));
      await tester.pumpAndSettle();
      expect(player.current, isNull);
      expect(find.text('专辑0'), findsNothing);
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

    testWidgets('shell Ctrl+L opens library cover flow on desktop',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
          MaterialApp(home: Shell(store: store, player: player)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('封面流'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(CoverFlowPage), findsOneWidget);
      expect(find.text('收藏专辑'), findsOneWidget);
      await finish(tester);
    });
  });
}
