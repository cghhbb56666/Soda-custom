import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:soda/main.dart';

void main() {
  test('song share payload encodes image link data', () {
    final payload = SodaSharePayload.song(Song(
      name: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      cover: 'https://example.com/c.jpg',
      durationMS: 269000,
      line: Line.one,
      handle: '186016',
    ));
    expect(payload.webUrl,
        startsWith('https://hao-music-source.hao030610.workers.dev/share?d='));
    // No blocked web link in the text WeChat receives.
    expect(payload.text, isNot(contains('http')));
    expect(payload.text, contains('SODA口令：'));
    expect(sodaShareCodeFromText(payload.text), payload.encoded);
    var encoded = payload.encoded;
    while (encoded.length % 4 != 0) {
      encoded += '=';
    }
    final dict = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(base64Url.decode(encoded))) as Map);
    expect(dict['t'], 'song');
    expect(dict['title'], '晴天');
    expect(dict['cover'], 'https://example.com/c.jpg');
    expect(dict['handle'], '186016');
    expect(dict['line'], 1);
  });

  test('own playlist share carries its songs', () {
    final payload = SodaSharePayload.ownPlaylist('我的歌单', [
      Song(name: 'a', artist: 'b', line: Line.two, handle: 'm1'),
    ]);
    var encoded = payload.encoded;
    while (encoded.length % 4 != 0) {
      encoded += '=';
    }
    final dict = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(base64Url.decode(encoded))) as Map);
    expect(dict['t'], 'mine');
    expect((dict['songs'] as List).length, 1);
  });
}
