import 'package:flutter_test/flutter_test.dart';
import 'package:soda/main.dart';

void main() {
  test('LRC parsing keeps timestamps and translation', () {
    final lines = Api.parseLrc(
      '[00:01.00]first\n[00:05.50]second',
      '[00:01.10]第一行',
    );
    expect(lines.length, 2);
    expect(lines.first.time, 1.0);
    expect(lines.first.translation, '第一行');
    expect(lines.last.time, 5.5);
  });

  test('Song json round trip', () {
    final song = Song(
      name: 'Cruel Summer',
      artist: 'Taylor Swift',
      line: Line.one,
      handle: '123',
      durationMS: 178000,
    );
    final back = Song.fromJson(song.toJson());
    expect(back.id, song.id);
    expect(back.durationText, '2:58');
  });
}
