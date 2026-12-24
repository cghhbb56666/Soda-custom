import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('line config endpoints apply with placeholders', () {
    Api.lineConfig = {
      'version': 11,
      'endpoints': {'wySearch': 'https://music.163.com/api/x/{id}'},
      'enabled': {'wy': false},
    };
    expect(Api.ep('wySearch', 'fallback', id: '9'),
        'https://music.163.com/api/x/9');
    expect(Api.ep('hot', 'fallback'), 'fallback');
    expect(Api.lineEnabled('wy'), isFalse);
    expect(Api.lineEnabled('tx'), isTrue);
    Api.lineConfig = {};
  });

  test('custom theme follows appearance', () {
    final light = sodaCustomSpec(Colors.red, Colors.white, darkMode: false);
    final dark = sodaCustomSpec(Colors.red, Colors.white, darkMode: true);
    expect(light.dark, isFalse);
    expect(dark.dark, isTrue);
  });

  test('player state persists queue and settings', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Store();
    final player = PlayerCtl(store);
    player.queue = [
      Song(name: 'a', artist: 'b', line: Line.one, handle: '1'),
    ];
    player.index = 0;
    player.volume = 0.5;
    player.speed = 1.25;
    player.shuffle = true;
    await player.saveState();
    final restored = PlayerCtl(store);
    await restored.restoreState();
    expect(restored.queue.single.name, 'a');
    expect(restored.volume, 0.5);
    expect(restored.speed, 1.25);
    expect(restored.shuffle, isTrue);
    player.dispose();
    restored.dispose();
  });

  test('build number is 175', () {
    expect(sodaBuild, 175);
  });

  test('http cover urls upgrade to https for Android', () {
    expect(sodaCoverUrl('http://p2.music.126.net/a/b.jpg'),
        'https://p2.music.126.net/a/b.jpg');
    expect(sodaCoverUrl('https://y.gtimg.cn/a.jpg'),
        'https://y.gtimg.cn/a.jpg');
    expect(sodaCoverUrl(null), isNull);
    expect(sodaCoverUrl(''), '');
    expect(sodaCoverUrl('/local/cover.jpg'), '/local/cover.jpg');
  });

  test('artist hero artwork parse prefers square motion', () {
    final parsed = AppleArtistArtwork.parse({
      'name': '歌手',
      'artwork': {'url': 'https://img.example/a/{w}x{h}bb.jpg'},
      'editorialArtwork': {
        'centeredFullscreenBackground': {
          'url': 'https://img.example/tall/{w}x{h}sr.jpg'
        },
      },
      'editorialVideo': {
        'motionArtistSquare1x1': {
          'video': 'https://video.example/square.m3u8'
        },
        'motionArtistFullscreen16x9': {
          'video': 'https://video.example/wide.m3u8'
        },
      },
    });
    expect(parsed?.videoUrl, 'https://video.example/square.m3u8');
    expect(parsed?.imageUrl, 'https://img.example/tall/1200x1200sr.jpg');
    expect(AppleArtistArtwork.parse({}), isNull);
    final info = AppleArtistArtwork.parse({
      'genreNames': ['粤语流行'],
      'editorialNotes': {'standard': '第一段。\n<br />\n第二段<b>加粗</b>。'},
    });
    expect(info?.genre, '粤语流行');
    expect(info?.bio, '第一段。\n\n第二段加粗。');
  });
}
