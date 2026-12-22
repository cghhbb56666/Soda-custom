import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(String name, Line line, String handle) =>
    Song(name: name, artist: '歌手', line: line, handle: handle);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('network', () {
    tearDown(() => Api.debugClientFactory = null);

    test('non-200, empty and invalid JSON are classified', () async {
      Future<ApiErrorKind> kindFor(http.Response response) async {
        Api.debugClientFactory = () => MockClient((_) async => response);
        try {
          await Api.debugJson(Uri.parse('https://example.invalid/x'));
          fail('should throw');
        } on ApiException catch (e) {
          return e.kind;
        }
      }

      expect(await kindFor(http.Response('nope', 500)), ApiErrorKind.http);
      expect(await kindFor(http.Response('', 200)), ApiErrorKind.empty);
      expect(await kindFor(http.Response('   ', 200)), ApiErrorKind.empty);
      expect(await kindFor(http.Response('<html>', 200)),
          ApiErrorKind.invalidJson);
    });

    test('socket failure is a connectivity error', () async {
      Api.debugClientFactory = () =>
          MockClient((_) async => throw const SocketException('dns failed'));
      await expectLater(
        Api.debugJson(Uri.parse('https://example.invalid/x')),
        throwsA(isA<ApiException>()
            .having((e) => e.kind, 'kind', ApiErrorKind.network)
            .having((e) => e.isConnectivity, 'isConnectivity', isTrue)),
      );
    });

    test('timeout covers a body that stalls mid-stream', () async {
      Api.debugClientFactory = () => MockClient.streaming((_, __) async {
            final controller = StreamController<List<int>>();
            controller.add(utf8.encode('{"partial":'));
            // Never completes: the read must time out, not hang.
            return http.StreamedResponse(controller.stream, 200);
          });
      await expectLater(
        Api.debugJson(Uri.parse('https://example.invalid/x'),
            timeout: const Duration(milliseconds: 200)),
        throwsA(isA<ApiException>()
            .having((e) => e.kind, 'kind', ApiErrorKind.timeout)),
      );
    });

    test('client is closed after success and after failure', () async {
      var closed = 0;
      Api.debugClientFactory = () => _CloseCountingClient(
            MockClient((_) async => http.Response('{"ok":1}', 200)),
            () => closed++,
          );
      expect(await Api.debugJson(Uri.parse('https://example.invalid/x')),
          {'ok': 1});
      expect(closed, 1);

      Api.debugClientFactory = () => _CloseCountingClient(
            MockClient((_) async => http.Response('bad', 503)),
            () => closed++,
          );
      await expectLater(Api.debugJson(Uri.parse('https://example.invalid/x')),
          throwsA(isA<ApiException>()));
      expect(closed, 2);
    });

    test('merge keeps other lines and versions, drops exact dupes', () {
      final merged = Api.mergeSearchResults([
        [song('晴天', Line.two, 'a'), song('晴天', Line.two, 'a')],
        [song('晴天', Line.one, 'a'), song('晴天 (Live)', Line.two, 'b')],
        [song('晴天', Line.three, 'c')],
      ]);
      expect(merged.length, 4);
      expect(merged.map((s) => s.line),
          [Line.two, Line.one, Line.two, Line.three]);
    });
  });

  group('library recovery', () {
    test('corrupt main restores backup and quarantines the damage', () async {
      final good = jsonEncode({
        'version': 2,
        'history': ['晴天'],
        'themeId': 'mint',
      });
      SharedPreferences.setMockInitialValues({
        'soda.library.v1': '{"history": [broken',
        'soda.library.v1.backup': good,
      });
      final store = Store();
      await store.load();
      expect(store.searchHistory, ['晴天']);
      expect(store.themeId, 'mint');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('soda.library.v1.corrupt'), '{"history": [broken');
      // The damaged main copy is left in place until a real save.
      expect(prefs.getString('soda.library.v1'), '{"history": [broken');
    });

    test('both copies corrupt: clean start, bytes preserved', () async {
      SharedPreferences.setMockInitialValues({
        'soda.library.v1': 'not json at all',
        'soda.library.v1.backup': '[1,2,3]',
      });
      final store = Store();
      await store.load();
      expect(store.liked, isEmpty);
      expect(store.saveError, isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('soda.library.v1.corrupt'), isNotNull);
    });

    test('one damaged section does not take the rest down', () async {
      SharedPreferences.setMockInitialValues({
        'soda.library.v1': jsonEncode({
          'history': ['稻香'],
          'liked': [
            {'name': '晴天', 'artist': '周杰伦', 'line': 'one', 'handle': '1'},
            'garbage-entry',
            {'name': 42},
          ],
          'playlists': [
            {
              'id': 'p1',
              'name': '我的歌单',
              'songs': [
                {'name': '夜曲', 'artist': '周杰伦', 'line': 'two', 'handle': '2'},
                7,
              ],
            },
            'garbage-playlist',
          ],
          'playCounts': {'one:1:晴天': 3, 'bad': 'many', 'neg': -2},
          'eqGains': [1, 'x', 0, 0, 0],
          'lyricScale': 99,
          'themeId': 'sea-salt',
        }),
      });
      final store = Store();
      await store.load();
      expect(store.searchHistory, ['稻香']);
      expect(store.liked.map((s) => s.name), ['晴天']);
      expect(store.playlists.single.songs.single.name, '夜曲');
      expect(store.playCounts, {'one:1:晴天': 3});
      expect(store.eqGains, List.filled(5, 0.0));
      expect(store.lyricScale, 1.6);
      expect(store.themeId, 'sea-salt');
    });

    test('save writes version, backup of previous, keeps unknown fields',
        () async {
      SharedPreferences.setMockInitialValues({
        'soda.library.v1': jsonEncode({
          'history': ['旧'],
          'futureField': {'nested': true},
        }),
      });
      final store = Store();
      await store.load();
      store.searchHistory = ['新'];
      await store.save();
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('soda.library.v1')!) as Map;
      expect(saved['version'], 2);
      expect(saved['history'], ['新']);
      expect(saved['futureField'], {'nested': true});
      final backup =
          jsonDecode(prefs.getString('soda.library.v1.backup')!) as Map;
      expect(backup['history'], ['旧']);
    });

    test('rapid saves land in call order, last one wins', () async {
      SharedPreferences.setMockInitialValues({});
      final store = Store();
      await store.load();
      final pending = <Future<void>>[];
      for (var i = 0; i < 10; i++) {
        store.searchHistory = ['第$i次'];
        pending.add(store.save());
      }
      await Future.wait(pending);
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('soda.library.v1')!) as Map;
      expect(saved['history'], ['第9次']);
      final backup =
          jsonDecode(prefs.getString('soda.library.v1.backup')!) as Map;
      expect(backup['history'], ['第8次']);
    });
  });

  group('lyrics', () {
    test('real YRC gives word timing, end and joined text', () {
      final sheet = Api.parseLyrics(
        lrc: '[00:01.00]你好世界\n[00:05.00]第二句',
        yrc:
            '[1000,2000](1000,500,0)你(1500,500,0)好 (2000,500,0)世(2500,500,0)界\n'
            '[5000,1000](5000,1000,0)第二句',
        translation: '',
      );
      expect(sheet.lines.length, 2);
      final first = sheet.lines.first;
      expect(first.hasWordTiming, isTrue);
      expect(first.time, 1.0);
      expect(first.end, 3.0);
      expect(first.text, '你好 世界');
      expect(first.words!.map((w) => w.text).join(), first.text);
      expect(first.words!.first.start, 1.0);
      expect(first.words!.first.end, 1.5);
    });

    test('LRC spread timing is never marked as real word timing', () {
      final sheet = Api.parseLyrics(
        lrc: '[00:01.00]你好世界\n[00:05.00]第二句歌词',
        yrc: '',
        translation: '',
      );
      expect(sheet.lines.first.hasWordTiming, isFalse);
      expect(sheet.lines.first.end, 5.0);
      expect(sheet.lines.last.end, 11.0); // capped at +6s
      expect(sheet.lines.first.words, isNotNull);
    });

    test('translation pairs mutually, never serves two lines', () {
      final sheet = Api.parseLyrics(
        lrc: '[00:01.00]第一句\n[00:01.40]第二句\n[00:10.00]第三句',
        yrc: '',
        translation: '[00:01.10]first\n[00:10.20]third',
        romaji: '[00:01.05]daiichi\n[00:10.10]daisan',
      );
      expect(sheet.lines[0].translation, 'first');
      expect(sheet.lines[1].translation, '');
      expect(sheet.lines[2].translation, 'third');
      expect(sheet.lines[0].romaji, 'daiichi');
      expect(sheet.lines[2].romaji, 'daisan');
    });

    test('offset, credits and instrumental marker', () {
      final sheet = Api.parseLyrics(
        lrc: '[offset:500]\n[00:02.00]词：某人\n[00:03.00]正文',
        yrc: '',
        translation: '',
      );
      expect(sheet.lines.single.text, '正文');
      expect(sheet.lines.single.time, 2.5);

      final instrumental = Api.parseLyrics(
        lrc: '[00:00.00]纯音乐，请欣赏',
        yrc: '',
        translation: '',
      );
      expect(instrumental.isInstrumental, isTrue);
      expect(instrumental.lines, isEmpty);

      final empty = Api.parseLyrics(lrc: '', yrc: '', translation: '');
      expect(empty.isInstrumental, isFalse);
      expect(empty.lines, isEmpty);
    });

    test('active index: same timestamp and background lines', () {
      LyricLine line(double t, {bool bg = false}) =>
          LyricLine.timed(time: t, end: t + 2, text: 'x', isBackground: bg);
      final lines = [line(0), line(5), line(5), line(6, bg: true), line(10)];
      expect(PlayerCtl.activeLyricIndex(lines, Duration.zero), 0);
      expect(
          PlayerCtl.activeLyricIndex(lines, const Duration(milliseconds: 5500)),
          1);
      expect(
          PlayerCtl.activeLyricIndex(lines, const Duration(milliseconds: 6500)),
          1);
      expect(
          PlayerCtl.activeLyricIndex(
              lines, const Duration(milliseconds: 10500)),
          4);
      expect(
          PlayerCtl.activeLyricIndex(
              [line(3, bg: true)], const Duration(seconds: 4)),
          -1);
      expect(PlayerCtl.activeLyricIndex(const [], Duration.zero), -1);
    });
  });

  group('queue', () {
    PlayerCtl playerWith(int count, int index) {
      final player = PlayerCtl(Store());
      player.queue = [
        for (var i = 0; i < count; i++) song('歌$i', Line.one, '$i'),
      ];
      player.index = index;
      return player;
    }

    test('move keeps the playing entry playing', () {
      final player = playerWith(5, 2);
      player.moveInQueue(2, 4);
      expect(player.queue.map((s) => s.name), ['歌0', '歌1', '歌3', '歌4', '歌2']);
      expect(player.index, 4);
      player.moveInQueue(0, 4);
      expect(player.index, 3);
      expect(player.current!.name, '歌2');
      player.moveInQueue(4, 0);
      expect(player.index, 4);
      expect(player.current!.name, '歌2');
      // Out-of-range moves are no-ops.
      player.moveInQueue(-1, 0);
      player.moveInQueue(99, 0);
      expect(player.current!.name, '歌2');
    });

    test('remove before current shifts, removing current stops', () {
      final player = playerWith(4, 2);
      player.removeFromQueue(0);
      expect(player.index, 1);
      expect(player.current!.name, '歌2');
      player.removeFromQueue(1);
      expect(player.index, -1);
      expect(player.current, isNull);
      expect(player.queue.map((s) => s.name), ['歌1', '歌3']);
      player.removeFromQueue(99);
      expect(player.queue.length, 2);
    });
  });

  group('theme values', () {
    test('all 12 palettes match the iOS table', () {
      const expected = {
        'cream': [0xFFF6F5F1, 0xFFFFFFFF, 0xFFD94B43],
        'vinyl': [0xFF101113, 0xFF1E1E20, 0xFFF06A60],
        'sea-salt': [0xFFECF4F7, 0xFFFFFFFF, 0xFF0E7FA8],
        'sakura': [0xFFFEF2F4, 0xFFFFFFFF, 0xFFE75480],
        'mint': [0xFFEEF8F0, 0xFFFFFFFF, 0xFF12A150],
        'amber': [0xFF181310, 0xFF2A211A, 0xFFF08C1E],
        'pure-white': [0xFFFFFFFF, 0xFFF2F2F4, 0xFF111111],
        'deep-sea': [0xFF081325, 0xFF14263E, 0xFF35A7E8],
        'milk-tea': [0xFFFAF3EB, 0xFFFFFFFF, 0xFFA9713F],
        'lime': [0xFFF2F9DC, 0xFFFFFFFF, 0xFF6FA800],
        'coral': [0xFFFFF2EC, 0xFFFFFFFF, 0xFFF06423],
        'graphite-gold': [0xFF1C1C1E, 0xFF2A292E, 0xFFD9A62E],
      };
      // The table pins each theme's original palette (light
      // for eight themes, dark for the four born dark); the
      // other scheme is covered by the themes test.
      const bornDark = {'vinyl', 'amber', 'deep-sea', 'graphite-gold'};
      for (final theme in sodaThemes) {
        final spec = theme.spec(darkMode: bornDark.contains(theme.id));
        final want = expected[theme.id]!;
        expect(spec.background, Color(want[0]), reason: theme.id);
        expect(spec.card, Color(want[1]), reason: theme.id);
        expect(spec.accent, Color(want[2]), reason: theme.id);
      }
    });

    test('custom derivation follows the shared formulas', () {
      final dark =
          sodaCustomSpec(const Color(0xFFD94B43), const Color(0xFF101113));
      expect(dark.dark, isTrue);
      expect(dark.text, const Color(0xFFF5F2EE));
      expect(
          dark.card, Color.lerp(const Color(0xFF101113), Colors.white, 0.10));
      final light =
          sodaCustomSpec(const Color(0xFFD94B43), const Color(0xFFF6F5F1));
      expect(light.dark, isFalse);
      expect(light.text, const Color(0xFF1D1B19));
      expect(
          light.card, Color.lerp(const Color(0xFFF6F5F1), Colors.black, 0.045));
    });
  });

  testWidgets('theme grid and song row survive 2x text on a small window',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = Store();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: SingleChildScrollView(
            child: Column(children: [
              SodaThemeGrid(store: store),
              SongRow(
                song: song('一首名字很长很长的歌曲标题用来测试溢出', Line.one, '1'),
                onTap: () {},
              ),
            ]),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });
}

class _CloseCountingClient extends http.BaseClient {
  _CloseCountingClient(this._inner, this._onClose);
  final http.Client _inner;
  final void Function() _onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    _onClose();
    _inner.close();
  }
}
