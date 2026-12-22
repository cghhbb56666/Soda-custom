import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(
  String handle, {
  String name = '歌',
  String artist = '歌手甲',
  int durationMS = 240000,
  Line line = Line.one,
}) =>
    Song(
      name: name,
      artist: artist,
      durationMS: durationMS,
      line: line,
      handle: handle,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('events', () {
    test('recordEvent is idempotent on the same id', () {
      final data = Soda30Data.fresh();
      final a = song('1', name: '甲歌');
      expect(data.recordEvent(SodaEventType.liked, a, id: 'like-1'), isTrue);
      expect(data.recordEvent(SodaEventType.liked, a, id: 'like-1'), isFalse);
      expect(data.events.length, 1);
      // A different id is a different action and lands.
      expect(
          data.recordEvent(SodaEventType.unliked, a, id: 'unlike-1'), isTrue);
      expect(data.events.length, 2);
    });

    test('old events JSON loads as track_started and round trips', () {
      final data = Soda30Data.fresh()
        ..applyJson(
            jsonDecode('{"events":[{"id":"one:1:甲歌","at":1700000000000},'
                '{"id":"one:2:乙歌","at":1700000060000}]}'));
      expect(data.events.length, 2);
      expect(data.events.every((e) => e.type == SodaEventType.trackStarted),
          isTrue);
      expect(data.playEvents.length, 2);
      final restored = Soda30Data.fresh()
        ..applyJson(jsonDecode(jsonEncode(data.toJson())));
      expect(restored.events.map((e) => e.songId), ['one:1:甲歌', 'one:2:乙歌']);
    });

    test('new event kinds and songless events survive JSON', () {
      final data = Soda30Data.fresh();
      data.recordEvent(SodaEventType.moodSelected, null, source: '夜晚');
      data.recordEvent(SodaEventType.searchPerformed, null, source: '周杰伦');
      data.recordPlayEvent(song('1', name: '甲歌'));
      final restored = Soda30Data.fresh()
        ..applyJson(jsonDecode(jsonEncode(data.toJson())));
      expect(restored.events.length, 3);
      expect(restored.events[0].type, SodaEventType.moodSelected);
      expect(restored.events[0].source, '夜晚');
      expect(restored.events[0].songId, isEmpty);
      expect(restored.events[1].source, '周杰伦');
      expect(restored.playEvents.length, 1);
    });

    test('recordPlayEvent still records a play and first-played', () {
      final data = Soda30Data.fresh();
      final a = song('1', name: '甲歌');
      final at = DateTime(2026, 12, 21, 9);
      data.recordPlayEvent(a, at: at);
      data.recordPlayEvent(a, at: at.add(const Duration(hours: 1)));
      expect(data.playEvents.length, 2);
      expect(data.firstPlayedMs[a.id], at.millisecondsSinceEpoch);
    });

    test('event log stays capped at maxEvents', () {
      final data = Soda30Data.fresh();
      final a = song('1', name: '甲歌');
      for (var i = 0; i < Soda30Data.maxEvents + 5; i++) {
        data.events.add(PlayEvent(a.id, i,
            type: SodaEventType.trackSkipped, eventId: 'skip-$i'));
      }
      data.recordEvent(SodaEventType.trackSkipped, a, id: 'skip-last');
      expect(data.events.length, Soda30Data.maxEvents);
      expect(data.events.first.eventId, 'skip-6');
      expect(data.events.last.eventId, 'skip-last');
    });
  });

  group('identity', () {
    test('same recording on another line merges', () {
      final a = song('1', name: '晴天', artist: '周杰伦');
      final b = song('9', name: '晴天', artist: '周杰伦', line: Line.two);
      expect(identityKey(a), identityKey(b));
      expect(sameIdentity(a, b), isTrue);
      expect(soda30Dedupe([a, b]).length, 1);
    });

    test('primary artist decides, featured guests do not split', () {
      final a = song('1', name: '合唱歌', artist: '歌手甲/歌手乙');
      final b = song('2', name: '合唱歌', artist: '歌手甲', line: Line.two);
      expect(sameIdentity(a, b), isTrue);
    });

    test('live, backing and cover versions never merge with studio', () {
      final studio = song('1', name: '晴天', artist: '周杰伦');
      final live = song('2', name: '晴天 (Live)', artist: '周杰伦');
      final backing = song('3', name: '晴天 (伴奏)', artist: '周杰伦');
      final cover = song('4', name: '晴天 (翻唱)', artist: '周杰伦');
      expect(sameIdentity(studio, live), isFalse);
      expect(sameIdentity(studio, backing), isFalse);
      expect(sameIdentity(studio, cover), isFalse);
      expect(soda30Dedupe([studio, live, backing, cover]).length, 4);
    });

    test('duration apart by more than eight seconds does not merge', () {
      final a = song('1', name: '晴天', artist: '周杰伦', durationMS: 240000);
      final near = song('2', name: '晴天', artist: '周杰伦', durationMS: 247000);
      final far = song('3', name: '晴天', artist: '周杰伦', durationMS: 260000);
      expect(sameIdentity(a, near), isTrue);
      expect(sameIdentity(a, far), isFalse);
      expect(soda30Dedupe([a, far]).length, 2);
    });
  });

  group('music profile', () {
    test(
        'weights: like strongest, completed positive, skip weak, '
        'dislike strongest negative', () {
      final store = Store();
      final liked = song('1', name: '喜欢的歌');
      final finished = song('2', name: '听完的歌', artist: '歌手乙');
      final skipped = song('3', name: '跳过的歌', artist: '歌手丙');
      final hated = song('4', name: '讨厌的歌', artist: '歌手丁');
      for (final s in [liked, finished, skipped, hated]) {
        store.playedSongs[s.id] = s;
      }
      store.liked.add(liked);
      final data = Soda30Data.fresh();
      data.recordEvent(SodaEventType.trackCompleted, finished);
      data.recordEvent(SodaEventType.trackSkipped, skipped);
      data.dislike(hated);
      final profile = MusicProfile.compute(store, data);
      expect(profile.affinityOf(liked), MusicProfile.likeWeight);
      expect(profile.affinityOf(finished), MusicProfile.completedWeight);
      expect(profile.affinityOf(skipped), MusicProfile.skippedWeight);
      expect(profile.affinityOf(hated),
          lessThanOrEqualTo(MusicProfile.dislikedWeight));
      expect(
          profile.affinityOf(liked), greaterThan(profile.affinityOf(finished)));
      expect(profile.affinityOf(finished), greaterThan(0));
      expect(profile.affinityOf(skipped), lessThan(0));
      expect(profile.affinityOf(hated), lessThan(profile.affinityOf(skipped)));
    });

    test('empty history is marked insufficient, real history is not', () {
      expect(MusicProfile.compute(Store(), Soda30Data.fresh()).insufficientData,
          isTrue);
      final store = Store();
      final a = song('1', name: '甲歌');
      store.playedSongs[a.id] = a;
      store.playCounts[a.id] = 6;
      final profile = MusicProfile.compute(store, Soda30Data.fresh());
      expect(profile.insufficientData, isFalse);
      expect(profile.artistPlays['歌手甲'], 6);
    });

    test('time buckets come from timed play starts only', () {
      final store = Store();
      final a = song('1', name: '甲歌');
      store.playedSongs[a.id] = a;
      final data = Soda30Data.fresh();
      data.recordPlayEvent(a, at: DateTime(2026, 12, 21, 8));
      data.recordPlayEvent(a, at: DateTime(2026, 12, 21, 21));
      data.recordEvent(SodaEventType.liked, a, at: DateTime(2026, 12, 21, 3));
      final profile = MusicProfile.compute(store, data);
      expect(profile.hourBuckets, [0, 1, 0, 1]);
      expect(profile.activeHour, anyOf(8, 21));
    });
  });

  group('recommendation scoring', () {
    test('identity dedupe and per-artist cap both hold', () {
      final store = Store();
      final candidates = <Song>[
        for (var i = 0; i < 6; i++) song('a$i', name: '甲歌$i', artist: '歌手甲'),
        song('dup', name: '甲歌0', artist: '歌手甲', line: Line.two),
        for (var i = 0; i < 4; i++) song('b$i', name: '乙歌$i', artist: '歌手乙'),
      ];
      final picks = recommendSongs(
        candidates: candidates,
        store: store,
        data: Soda30Data.fresh(),
        take: 20,
        maxPerArtist: 3,
      );
      final identities = picks.map((p) => identityKey(p.song)).toList();
      expect(identities.toSet().length, identities.length);
      expect(picks.where((p) => p.song.artist == '歌手甲').length, 3);
      expect(picks.where((p) => p.song.artist == '歌手乙').length, 3);
      expect(picks.every((p) => p.reason.isNotEmpty), isTrue);
    });

    test('negative feedback is filtered, liked artist ranks up', () {
      final store = Store();
      final liked = song('0', name: '喜欢的歌', artist: '歌手甲');
      store.liked.add(liked);
      store.playedSongs[liked.id] = liked;
      final data = Soda30Data.fresh();
      final hated = song('1', name: '讨厌的歌', artist: '歌手乙');
      store.playedSongs[hated.id] = hated;
      data.dislike(hated);
      final skippedTwice = song('2', name: '总跳过的歌', artist: '歌手丙');
      store.playedSongs[skippedTwice.id] = skippedTwice;
      data.recordEvent(SodaEventType.trackSkipped, skippedTwice, id: 's1');
      data.recordEvent(SodaEventType.trackSkipped, skippedTwice, id: 's2');
      final freshSameArtist = song('3', name: '新歌', artist: '歌手甲');
      final freshOther = song('4', name: '别的歌', artist: '歌手丁');
      final picks = recommendSongs(
        candidates: [hated, skippedTwice, freshOther, freshSameArtist],
        store: store,
        data: data,
      );
      expect(picks.map((p) => p.song.id), [freshSameArtist.id, freshOther.id]);
      expect(picks.first.reason, contains('喜欢的歌手'));
    });

    test('discovery rank shares the scorer and its cap', () {
      final store = Store();
      final candidates = <Song>[
        for (var i = 0; i < 5; i++) song('a$i', name: '甲歌$i', artist: '歌手甲'),
        song('b0', name: '乙歌', artist: '歌手乙'),
      ];
      final picks = DiscoveryEngine.rank(
          candidates: candidates, store: store, data: Soda30Data.fresh());
      expect(picks.where((p) => p.song.artist == '歌手甲').length, 3);
      expect(picks.length, 4);
    });
  });
}
