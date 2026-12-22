import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
    Api.debugClientFactory = null;
  });

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    disposed = true;
  }

  test('AutoMix defaults off and persists', () async {
    expect(store.autoMix, isFalse);
    store.autoMix = true;
    await store.save();
    final restored = Store();
    await restored.load();
    expect(restored.autoMix, isTrue);
  });

  test('AlbumItem carries type/year and shelves split EP only with data', () {
    final album = AlbumItem.fromJson({
      'id': 'a1',
      'name': '专辑',
      'artist': '歌手一',
      'line': 'one',
      'type': 'EP',
      'year': 2024,
    });
    expect(album.isEpOrSingle, isTrue);
    expect(album.toJson()['year'], 2024);

    final plain = AlbumItem(id: 'a2', name: '无类型', line: Line.one);
    final (full, eps) = soda60SplitAlbums([album, plain]);
    expect(full.map((a) => a.id), ['a2']);
    expect(eps.map((a) => a.id), ['a1']);
    expect(soda60SplitAlbums([plain]).$2, isEmpty);
  });

  test('library cover flow has a followed-artists category', () {
    store.favoriteArtists
        .add(ArtistItem(id: 'ar1', name: '歌手一', line: Line.one));
    final items = soda60LibraryItems(store, CoverFlowLibraryCategory.artists);
    expect(items.single.title, '歌手一');
    expect(items.single.artist!.id, 'ar1');
    expect(CoverFlowLibraryCategory.artists.label, '关注歌手');
  });

  testWidgets('artist detail follows with follow wording and shares',
      (tester) async {
    final artist = ArtistItem(id: 'ar1', name: '歌手一', line: Line.one);
    await tester.pumpWidget(MaterialApp(
      home: SodaDetailPage(
        store: store,
        player: player,
        title: artist.name,
        subtitle: '歌手',
        kind: SodaDetailKind.artist,
        artist: artist,
        initialSongs: [song('1')],
      ),
    ));
    await tester.pump();
    expect(find.text('关注'), findsOneWidget);
    expect(find.text('分享'), findsOneWidget);
    await tester.tap(find.text('关注'));
    await tester.pump();
    expect(find.text('已关注'), findsOneWidget);
    expect(store.isFavoriteArtist(artist), isTrue);
    await finish(tester);
  });

  testWidgets('local playlist renames and removes songs', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final playlist = Playlist(
      id: 'p1',
      name: '旧名字',
      songs: [song('1'), song('2')],
    );
    store.playlists.add(playlist);
    await tester.pumpWidget(MaterialApp(
      home: SodaDetailPage.localPlaylist(
          store: store, player: player, playlist: playlist),
    ));
    await tester.pump();
    expect(find.text('分享'), findsOneWidget);
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '新名字');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(playlist.name, '新名字');
    expect(find.text('新名字'), findsWidgets);

    await tester.tap(find.byTooltip('移出歌单').first);
    await tester.pump();
    expect(playlist.songs.map((s) => s.handle), ['2']);
    await finish(tester);
  });

  testWidgets('empty playlist batch-download chip is disabled', (tester) async {
    final playlist = Playlist(id: 'p1', name: '空歌单');
    store.playlists.add(playlist);
    await tester.pumpWidget(MaterialApp(
      home: SodaDetailPage.localPlaylist(
          store: store, player: player, playlist: playlist),
    ));
    await tester.pump();
    final chip = tester.widget<SodaChip>(
      find.ancestor(of: find.text('批量下载'), matching: find.byType(SodaChip)),
    );
    expect(chip.onTap, isNull);
    await finish(tester);
  });

  testWidgets('EQ page is honestly disabled where unsupported', (tester) async {
    await tester
        .pumpWidget(MaterialApp(home: EqPage(store: store, player: player)));
    await tester.pump();
    final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    if (sodaEqSupported) {
      expect(tile.onChanged, isNotNull);
    } else {
      expect(tile.onChanged, isNull);
      expect(find.textContaining('Windows 上不可用'), findsWidgets);
    }
    await finish(tester);
  });

  testWidgets('lyrics show loading instead of 暂无歌词 while fetching',
      (tester) async {
    player.queue = [song('1')];
    player.index = 0;
    player.lyricsLoading = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: LyricsView(store: store, player: player)),
    ));
    await tester.pump();
    expect(find.text('歌词加载中…'), findsOneWidget);
    expect(find.text('暂无歌词'), findsNothing);
    await finish(tester);
  });

  testWidgets('playlist detail shows related playlists shelf', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    store.offline = false;
    Api.debugClientFactory = () => MockClient((_) async => http.Response(
          jsonEncode({
            'result': {
              'playlists': [
                {
                  'id': 99,
                  'name': '相关的歌单',
                  'coverImgUrl': '',
                  'trackCount': 12,
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        ));
    final item =
        PlaylistItem(id: 'p9', name: '我的收藏单', count: 2, line: Line.one);
    await tester.pumpWidget(MaterialApp(
      home: SodaDetailPage(
        store: store,
        player: player,
        title: item.name,
        subtitle: '歌单',
        kind: SodaDetailKind.playlist,
        playlistItem: item,
        loadSongs: () async => [song('1'), song('2')],
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('相关歌单'), findsOneWidget);
    expect(find.text('相关的歌单'), findsOneWidget);
    expect(find.textContaining('常出现的歌手'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('search all-category failure shows failure and retry',
      (tester) async {
    store.offline = false;
    Api.debugClientFactory = () => MockClient(
          (_) async => throw http.ClientException('down'),
        );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SearchPage(store: store, player: player)),
    ));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '歌手一');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('搜索失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('没搜到歌曲'), findsNothing);
    await finish(tester);
  });

  testWidgets('roam offline shows an honest empty state', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    store.recent.add(song('1'));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: RoamPage(store: store, player: player)),
    ));
    await tester.pump();
    await tester.pump();
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('离线模式，暂时没有推荐'), findsWidgets);
    expect(find.text('换一批'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Ctrl+K focuses the search field, narrow Ctrl+Q opens queue',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await player.playQueue([song('1'), song('2')], 0);
    await tester
        .pumpWidget(MaterialApp(home: Shell(store: store, player: player)));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.focusNode!.hasFocus, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('播放队列'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('cover flow mouse wheel flips and snaps to next cover',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await player.playQueue([song('1'), song('2'), song('3')], 0);
    await tester.pumpWidget(MaterialApp(
      home: CoverFlowPage(store: store, player: player),
    ));
    await tester.pumpAndSettle();
    expect(player.current!.handle, '1');
    await tester.sendEventToBinding(const PointerScrollEvent(
      position: Offset(500, 400),
      scrollDelta: Offset(0, 120),
    ));
    await tester.pumpAndSettle();
    expect(player.current!.handle, '2');
    await finish(tester);
  });

  testWidgets('AutoMix fades between tracks and still lands', (tester) async {
    store.offline = false;
    store.autoMix = true;
    await player.playQueue([song('1'), song('2')], 0);
    player.playing = true;
    final attempt = player.playQueue([song('1'), song('2')], 1);
    await tester.pump(const Duration(milliseconds: 700));
    await attempt;
    expect(player.current!.handle, '2');
    expect(player.error, isNull);
    expect(store.playCounts.length, 2);
    // Let the fade-in ramp finish so no timer outlives the test.
    await tester.pump(const Duration(milliseconds: 700));
    await finish(tester);
  });

  testWidgets('batch download shows progress and can cancel', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final gate = Completer<String>();
    PlayerCtl.debugResolve = (s, _) => gate.future;
    final playlist = Playlist(
      id: 'p1',
      name: '歌单',
      songs: [song('1'), song('2')],
    );
    store.playlists.add(playlist);
    await tester.pumpWidget(MaterialApp(
      home: SodaDetailPage.localPlaylist(
          store: store, player: player, playlist: playlist),
    ));
    await tester.pump();
    await tester.tap(find.text('批量下载'));
    await tester.pump();
    expect(find.text('下载中 0/2'), findsOneWidget);
    expect(find.text('取消下载'), findsOneWidget);
    await tester.tap(find.text('取消下载'));
    await tester.pump();
    // The in-flight song fails; cancel then stops the rest.
    gate.completeError(Exception('down'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('已取消批量下载'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('artist shelves split EP and playlist shelf appears',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final artist = ArtistItem(id: 'ar1', name: '歌手一', line: Line.one);
    await tester.pumpWidget(MaterialApp(
      home: SodaDetailPage(
        store: store,
        player: player,
        title: artist.name,
        subtitle: '歌手',
        kind: SodaDetailKind.artist,
        artist: artist,
        initialSongs: [song('1')],
        relatedLoader: () async => SodaRelated(albums: [
          AlbumItem(
              id: 'a1',
              name: '大专辑',
              artist: '歌手一',
              line: Line.one,
              type: '专辑',
              year: 2023),
          AlbumItem(
              id: 'a2',
              name: '小单曲',
              artist: '歌手一',
              line: Line.one,
              type: 'Single',
              year: 2024),
        ]),
      ),
    ));
    await tester.pump();
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('EP·单曲'), findsOneWidget);
    expect(find.text('小单曲'), findsOneWidget);
    await finish(tester);
  });
}
