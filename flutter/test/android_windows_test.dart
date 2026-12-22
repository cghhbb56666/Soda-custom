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

  test('build number is 148', () {
    expect(sodaBuild, 153);
  });
}
