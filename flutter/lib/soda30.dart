part of 'main.dart';

// Soda 4.0 (Android + Windows): smart discovery, radio,
// mood, visualizer, music DNA, memories, insights, audio lab,
// smart library and stronger backup. Everything is computed from
// real local data (liked / recent / play counts / timed play
// events recorded from now on) plus real catalog search results.
// Nothing is invented: unknown audio facts stay 未知, and the
// visualizer is an honest rhythm preview driven by playback
// position and lyric timing, never a fake spectrum (the player
// exposes no PCM/FFT data on either platform).

// ------------------------------ data ---------------------------------------

/// Event kinds recorded in the timed log. The same names are
/// used on every platform so a profile means the same thing
/// everywhere. Older records carry no kind and read back as
/// [SodaEventType.trackStarted], which is what they were.
abstract final class SodaEventType {
  static const trackStarted = 'track_started';
  static const trackCompleted = 'track_completed';
  static const trackSkipped = 'track_skipped';
  static const liked = 'liked';
  static const unliked = 'unliked';
  static const disliked = 'disliked';
  static const searchPerformed = 'search_performed';
  static const moodSelected = 'mood_selected';
  static const recommendationAccepted = 'recommendation_accepted';
  static const recommendationRejected = 'recommendation_rejected';
  static const playlistCreated = 'playlist_created';
  static const playlistUpdated = 'playlist_updated';
  static const queueChanged = 'queue_changed';
  static const downloadCompleted = 'download_completed';
  static const artistFollowed = 'artist_followed';
  static const artistUnfollowed = 'artist_unfollowed';

  /// All sixteen kinds, in task-book order.
  static const all = [
    trackStarted,
    trackCompleted,
    trackSkipped,
    liked,
    unliked,
    disliked,
    searchPerformed,
    moodSelected,
    recommendationAccepted,
    recommendationRejected,
    playlistCreated,
    playlistUpdated,
    queueChanged,
    downloadCompleted,
    artistFollowed,
    artistUnfollowed,
  ];
}

/// One entry in the timed log. [songId] is empty for events
/// that are not about one song (a search, a mood, a new
/// playlist); [source] then carries the word, mood or name.
/// [eventId] makes recording idempotent: the same id never
/// lands twice, so a hook that fires again cannot double up.
class PlayEvent {
  const PlayEvent(this.songId, this.atMs,
      {this.type = SodaEventType.trackStarted, this.source, this.eventId});
  final String songId;
  final int atMs;
  final String type;
  final String? source;
  final String? eventId;
  DateTime get at => DateTime.fromMillisecondsSinceEpoch(atMs);
  bool get isPlay => type == SodaEventType.trackStarted;
  Map<String, dynamic> toJson() => {
        'id': songId,
        'at': atMs,
        if (type != SodaEventType.trackStarted) 'type': type,
        if (source != null) 'source': source,
        if (eventId != null) 'eventId': eventId,
      };
  static PlayEvent? fromJson(dynamic v) {
    if (v is! Map) return null;
    final id = v['id'];
    final at = v['at'];
    if (at is! num) return null;
    final type = v['type'];
    final songId = id is String ? id : '';
    // A record with neither a song nor a kind is junk; an old
    // record has a song and no kind, a new songless record has
    // a kind and an empty song.
    if (songId.isEmpty && type is! String) return null;
    return PlayEvent(
      songId,
      at.toInt(),
      type:
          type is String && type.isNotEmpty ? type : SodaEventType.trackStarted,
      source: v['source'] is String ? v['source'] as String : null,
      eventId: v['eventId'] is String ? v['eventId'] as String : null,
    );
  }
}

class CustomEqPreset {
  const CustomEqPreset(this.name, this.gains);
  final String name;
  final List<double> gains;
  Map<String, dynamic> toJson() => {'name': name, 'gains': gains};
  static CustomEqPreset? fromJson(dynamic v) {
    if (v is! Map) return null;
    final name = v['name'];
    final gains = v['gains'];
    if (name is! String || name.trim().isEmpty || gains is! List) return null;
    if (gains.length != 5 || gains.any((g) => g is! num)) return null;
    return CustomEqPreset(
      name.trim(),
      [for (final g in gains) (g as num).toDouble().clamp(-12.0, 12.0)],
    );
  }
}

/// A saved smart-playlist rule, re-evaluated against the library
/// every time it is opened (dynamic, never frozen).
class SmartRule {
  const SmartRule({
    required this.name,
    this.artistContains = '',
    this.minPlays = 0,
    this.likedOnly = false,
    this.downloadedOnly = false,
    this.missingCoverOnly = false,
  });
  final String name;
  final String artistContains;
  final int minPlays;
  final bool likedOnly;
  final bool downloadedOnly;
  final bool missingCoverOnly;

  Map<String, dynamic> toJson() => {
        'name': name,
        'artistContains': artistContains,
        'minPlays': minPlays,
        'likedOnly': likedOnly,
        'downloadedOnly': downloadedOnly,
        'missingCoverOnly': missingCoverOnly,
      };

  static SmartRule? fromJson(dynamic v) {
    if (v is! Map) return null;
    final name = v['name'];
    if (name is! String || name.trim().isEmpty) return null;
    return SmartRule(
      name: name.trim(),
      artistContains:
          v['artistContains'] is String ? v['artistContains'] as String : '',
      minPlays: v['minPlays'] is num ? (v['minPlays'] as num).toInt() : 0,
      likedOnly: v['likedOnly'] == true,
      downloadedOnly: v['downloadedOnly'] == true,
      missingCoverOnly: v['missingCoverOnly'] == true,
    );
  }

  String get summary {
    final parts = <String>[
      if (artistContains.isNotEmpty) '歌手含「$artistContains」',
      if (minPlays > 0) '播放不少于 $minPlays 次',
      if (likedOnly) '只看我喜欢',
      if (downloadedOnly) '只看已下载',
      if (missingCoverOnly) '只看缺封面',
    ];
    return parts.isEmpty ? '全部歌曲' : parts.join(' · ');
  }
}

/// One past radio station, so the radio page can offer its
/// real history and restart the same station in one tap.
class RadioHistoryEntry {
  const RadioHistoryEntry({
    required this.kind,
    required this.label,
    required this.seed,
    required this.atMs,
    this.style = '',
    this.mood = '',
  });
  final String kind;
  final String label;
  final String seed;
  final int atMs;
  final String style;
  final String mood;
  Map<String, dynamic> toJson() => {
        'kind': kind,
        'label': label,
        'seed': seed,
        'at': atMs,
        if (style.isNotEmpty) 'style': style,
        if (mood.isNotEmpty) 'mood': mood,
      };
  static RadioHistoryEntry? fromJson(dynamic v) {
    if (v is! Map) return null;
    final kind = v['kind'];
    final label = v['label'];
    final at = v['at'];
    if (kind is! String || label is! String || at is! num) return null;
    return RadioHistoryEntry(
      kind: kind,
      label: label,
      seed: v['seed'] is String ? v['seed'] as String : '',
      atMs: at.toInt(),
      style: v['style'] is String ? v['style'] as String : '',
      mood: v['mood'] is String ? v['mood'] as String : '',
    );
  }
}

/// Premium-side state kept beside the library snapshot under its
/// own key, so older builds never see or strip it.
class Soda30Data extends ChangeNotifier {
  Soda30Data._();
  static final Soda30Data instance = Soda30Data._();

  /// Fresh, unshared instance for tests.
  @visibleForTesting
  factory Soda30Data.fresh() => Soda30Data._().._loaded = true;

  static const _key = 'soda.premium.v1';
  static const maxEvents = 3000;

  final Set<String> dislikedIds = {};
  final Set<String> dislikedArtists = {};
  final List<PlayEvent> events = [];
  final Map<String, int> firstPlayedMs = {};
  final List<CustomEqPreset> customEqPresets = [];
  final List<SmartRule> smartRules = [];
  int visualizerEffect = 0;
  bool visualizerReduceMotion = false;
  String dailyDate = '';
  List<Song> dailySongs = [];

  /// Mood names the user pinned as favourites.
  final Set<String> favoriteMoods = {};

  /// Past radio stations, newest first, capped at 20.
  final List<RadioHistoryEntry> radioHistory = [];

  /// Cover Flow library category last browsed, and the centre
  /// position remembered per mode/category key.
  int coverFlowCategory = 0;
  final Map<String, int> coverFlowPositions = {};
  bool _loaded = false;
  Future<void> _saveChain = Future.value();

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) applyJson(jsonDecode(raw));
    } catch (_) {
// Damaged premium state must never block the library.
    }
    notifyListeners();
  }

  void applyJson(dynamic decoded) {
    if (decoded is! Map) return;
    final j = Map<String, dynamic>.from(decoded);
    dislikedIds
      ..clear()
      ..addAll(_stringList(j['dislikedIds']));
    dislikedArtists
      ..clear()
      ..addAll(_stringList(j['dislikedArtists']));
    events
      ..clear()
      ..addAll([
        for (final e in (j['events'] as List? ?? const []))
          if (PlayEvent.fromJson(e) case final event?) event,
      ]);
    firstPlayedMs.clear();
    if (j['firstPlayedMs'] is Map) {
      (j['firstPlayedMs'] as Map).forEach((k, v) {
        if (v is num) firstPlayedMs['$k'] = v.toInt();
      });
    }
    customEqPresets
      ..clear()
      ..addAll([
        for (final e in (j['customEqPresets'] as List? ?? const []))
          if (CustomEqPreset.fromJson(e) case final preset?) preset,
      ]);
    smartRules
      ..clear()
      ..addAll([
        for (final e in (j['smartRules'] as List? ?? const []))
          if (SmartRule.fromJson(e) case final rule?) rule,
      ]);
    visualizerEffect = j['visualizerEffect'] is num
        ? (j['visualizerEffect'] as num).toInt()
        : 0;
    visualizerReduceMotion = j['visualizerReduceMotion'] == true;
    dailyDate = j['dailyDate'] is String ? j['dailyDate'] as String : '';
    dailySongs = [
      for (final e in (j['dailySongs'] as List? ?? const []))
        if (e is Map) Song.fromJson(Map<String, dynamic>.from(e)),
    ];
    favoriteMoods
      ..clear()
      ..addAll(_stringList(j['favoriteMoods']));
    radioHistory
      ..clear()
      ..addAll([
        for (final e in (j['radioHistory'] as List? ?? const []))
          if (RadioHistoryEntry.fromJson(e) case final entry?) entry,
      ]);
    coverFlowCategory =
        j['coverFlowCategory'] is num ? (j['coverFlowCategory'] as num).toInt() : 0;
    coverFlowPositions.clear();
    if (j['coverFlowPositions'] is Map) {
      (j['coverFlowPositions'] as Map).forEach((k, v) {
        if (v is num) coverFlowPositions['$k'] = v.toInt();
      });
    }
  }

  static List<String> _stringList(dynamic v) => v is List
      ? [
          for (final e in v)
            if (e is String) e
        ]
      : const [];

  Map<String, dynamic> toJson() => {
        'version': 1,
        'dislikedIds': dislikedIds.toList(),
        'dislikedArtists': dislikedArtists.toList(),
        'events': events.map((e) => e.toJson()).toList(),
        'firstPlayedMs': firstPlayedMs,
        'customEqPresets': customEqPresets.map((p) => p.toJson()).toList(),
        'smartRules': smartRules.map((r) => r.toJson()).toList(),
        'visualizerEffect': visualizerEffect,
        'visualizerReduceMotion': visualizerReduceMotion,
        'dailyDate': dailyDate,
        'dailySongs': dailySongs.map((s) => s.toJson()).toList(),
        'favoriteMoods': favoriteMoods.toList(),
        'radioHistory': radioHistory.map((e) => e.toJson()).toList(),
        'coverFlowCategory': coverFlowCategory,
        'coverFlowPositions': coverFlowPositions,
      };

  Future<void> save() {
    final encoded = jsonEncode(toJson());
    final run = _saveChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_key, encoded);
      } catch (_) {}
    });
    _saveChain = run.catchError((_) {});
    notifyListeners();
    return run;
  }

  int _eventCounter = 0;

  /// Records one timed event. Returns false when [id] was
  /// already recorded, so the same action can never count
  /// twice. Without an [id] a fresh one is minted per call.
  /// The log stays capped at [maxEvents], oldest first out.
  bool recordEvent(String type, Song? song,
      {String? source, String? id, DateTime? at}) {
    if (!_loaded) {
      // Never save over stored premium state before reading it.
      load()
          .then((_) => recordEvent(type, song, source: source, id: id, at: at));
      return false;
    }
    if (id != null && events.any((e) => e.eventId == id)) return false;
    final when = at ?? DateTime.now();
    final eventId = id ??
        '$type:${when.millisecondsSinceEpoch}:${_eventCounter++}:${song?.id ?? source ?? ''}';
    events.add(PlayEvent(song?.id ?? '', when.millisecondsSinceEpoch,
        type: type, source: source, eventId: eventId));
    if (events.length > maxEvents) {
      events.removeRange(0, events.length - maxEvents);
    }
    if (type == SodaEventType.trackStarted && song != null) {
      firstPlayedMs.putIfAbsent(song.id, () => when.millisecondsSinceEpoch);
    }
    save();
    return true;
  }

  /// Timed play record: the honest basis for memories, trends and
  /// time-of-day insights. Older plays only have counts, and the
  /// UI says so instead of inventing times for them.
  void recordPlayEvent(Song song, {DateTime? at, String? source}) {
    recordEvent(SodaEventType.trackStarted, song, at: at, source: source);
  }

  /// Play-start events only: the basis every play statistic
  /// (memories, trends, time of day) is computed from, so
  /// likes, skips and searches never inflate a play count.
  List<PlayEvent> get playEvents => [
        for (final e in events)
          if (e.isPlay) e
      ];

  bool isDisliked(Song song) =>
      dislikedIds.contains(song.id) ||
      Api.splitArtists(song.artist)
          .any((a) => dislikedArtists.contains(a.trim()));

  void dislike(Song song, {bool artistToo = false}) {
    dislikedIds.add(song.id);
    if (artistToo) {
      for (final a in Api.splitArtists(song.artist)) {
        if (a.trim().isNotEmpty) dislikedArtists.add(a.trim());
      }
    }
    dailySongs.removeWhere((s) => s.id == song.id);
    recordEvent(SodaEventType.disliked, song,
        source: artistToo ? 'song+artist' : 'song');
    save();
  }

  void undislike(Song song) {
    dislikedIds.remove(song.id);
    save();
  }

  void clearDislikes() {
    dislikedIds.clear();
    dislikedArtists.clear();
    save();
  }

  bool toggleFavoriteMood(String name) {
    final now = !favoriteMoods.contains(name);
    if (now) {
      favoriteMoods.add(name);
    } else {
      favoriteMoods.remove(name);
    }
    save();
    return now;
  }

  void addRadioHistory(RadioHistoryEntry entry) {
    radioHistory.removeWhere(
        (e) => e.kind == entry.kind && e.seed == entry.seed);
    radioHistory.insert(0, entry);
    if (radioHistory.length > 20) {
      radioHistory.removeRange(20, radioHistory.length);
    }
    save();
  }

  void rememberCoverFlow({int? category, String? key, int? position}) {
    if (category != null) coverFlowCategory = category;
    if (key != null && position != null) {
      coverFlowPositions[key] = position;
    }
    save();
  }

  /// Privacy: erase the timed records behind one memory shelf.
  /// Likes, playlists and play counts are untouched; only the
  /// dated log (and first-played stamps) for these songs go.
  int deleteTimedRecordsFor(Set<String> songIds) {
    final before = events.length;
    events.removeWhere((e) => songIds.contains(e.songId));
    for (final id in songIds) {
      firstPlayedMs.remove(id);
    }
    save();
    return before - events.length;
  }

  /// Privacy: erase the whole timed log and first-played stamps.
  int clearTimedRecords() {
    final removed = events.length;
    events.clear();
    firstPlayedMs.clear();
    save();
    return removed;
  }
}

// --------------------------- pure helpers ----------------------------------

String soda30Norm(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[\s\-_·・,，.。!！?？:：;；()（）\[\]"“”‘’]'), '');

String soda30SongKey(Song song) => identityKey(song);

const _versionWords = [
  'live',
  '现场',
  '演唱会',
  '伴奏',
  'instrumental',
  '纯音乐',
  '翻唱',
  'cover',
  'remix',
  '混音',
  'dj版',
  'acoustic',
  '不插电',
  'demo',
  '加速',
  '减速',
];

/// Title with version words taken out, so the studio cut and
/// its live cut share a base while the markers below keep
/// them apart as different recordings.
String _baseTitle(String name) {
  var title = name.toLowerCase();
  // Bracketed tails usually carry the version note.
  title = title.replaceAll(RegExp(r'[\(（\[【][^\)）\]】]*[\)）\]】]'), ' ');
  for (final word in _versionWords) {
    title = title.replaceAll(word, ' ');
  }
  return soda30Norm(title);
}

/// The one identity a recording has across lines: normalized
/// base title, primary artist, and its version markers
/// (live / backing / cover / remix ...), so the same song on
/// another line merges and a different version never does.
String identityKey(Song song) {
  final artists = Api.splitArtists(song.artist);
  final primary = artists.isEmpty ? song.artist : artists.first;
  final markers = Api.versionMarkers(song.name).toList()..sort();
  return '${_baseTitle(song.name)}|${soda30Norm(primary)}|${markers.join('+')}';
}

/// Same recording: same identity, and durations that agree
/// within eight seconds when both are known. A longer or
/// shorter cut is a different recording and stays separate.
bool sameIdentity(Song a, Song b) {
  if (identityKey(a) != identityKey(b)) return false;
  if (a.durationMS > 0 && b.durationMS > 0) {
    return (a.durationMS - b.durationMS).abs() <= 8000;
  }
  return true;
}

/// Drops exact repeats and the same recording on another
/// line, keeping the first (best-ranked) one. Different
/// versions and cuts more than eight seconds apart stay.
List<Song> soda30Dedupe(Iterable<Song> songs,
    {Set<String> excludeIds = const {}}) {
  final seenIds = <String>{};
  final out = <Song>[];
  final keptKeys = <String>[];
  for (final song in songs) {
    if (song.name.trim().isEmpty || excludeIds.contains(song.id)) continue;
    if (!seenIds.add(song.id)) continue;
    final key = identityKey(song);
    var duplicate = false;
    for (var i = 0; i < out.length; i++) {
      if (keptKeys[i] != key) continue;
      final kept = out[i];
      if (kept.durationMS <= 0 ||
          song.durationMS <= 0 ||
          (kept.durationMS - song.durationMS).abs() <= 8000) {
        duplicate = true;
        break;
      }
    }
    if (duplicate) continue;
    out.add(song);
    keptKeys.add(key);
  }
  return out;
}

/// Every distinct song the user actually has: liked, recent,
/// downloads, playlists and played history, deduped.
List<Song> soda30LibrarySongs(Store store) => soda30Dedupe([
      ...store.liked,
      ...store.recent,
      ...store.downloads,
      for (final p in store.playlists) ...p.songs,
      ...store.playedSongs.values,
    ]);

Map<String, int> soda30ArtistPlays(Store store) {
  final counts = <String, int>{};
  store.playCounts.forEach((id, n) {
    final song = store.playedSongs[id];
    if (song == null || n <= 0) return;
    for (final artist in Api.splitArtists(song.artist)) {
      final name = artist.trim();
      if (name.isNotEmpty) counts[name] = (counts[name] ?? 0) + n;
    }
  });
  return counts;
}

List<MapEntry<String, int>> soda30Ranked(Map<String, int> counts,
    {int take = 10}) {
  final entries = counts.entries.where((e) => e.value > 0).toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return entries.take(take).toList();
}

int soda30Hash(String input) {
  var hash = 0x811c9dc5;
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

/// Deterministic per-day ordering: the same list on the same day
/// always yields the same daily picks, a new day reshuffles.
List<Song> soda30DailyOrder(List<Song> songs, String dateKey) {
  final copy = List<Song>.of(songs);
  copy.sort((a, b) =>
      soda30Hash('$dateKey|${a.id}').compareTo(soda30Hash('$dateKey|${b.id}')));
  return copy;
}

String soda30DateKey(DateTime now) =>
    '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

// ------------------------- music profile -----------------------------------

/// Taste derived from real signals only: current likes,
/// play counts and the timed event log. Weights are fixed
/// and readable: a like is a strong yes, a finished play a
/// plain yes, a skip a weak no, a dislike a strong no.
/// Discovery, radio and mood all score through this one
/// profile instead of keeping separate opinions.
class MusicProfile {
  const MusicProfile({
    required this.songAffinity,
    required this.artistAffinity,
    required this.artistPlays,
    required this.likedArtists,
    required this.hourBuckets,
    required this.activeHour,
    required this.exploreRate,
    required this.signalCount,
  });

  /// By [identityKey]: how this recording itself is regarded.
  final Map<String, double> songAffinity;

  /// By normalized artist name.
  final Map<String, double> artistAffinity;
  final Map<String, int> artistPlays;
  final Set<String> likedArtists;

  /// 凌晨 / 上午 / 下午 / 晚上 play starts from the timed log.
  final List<int> hourBuckets;

  /// Most common listening hour, -1 with no timed plays yet.
  final int activeHour;

  /// Songs heard exactly once, as a share of distinct songs.
  final double exploreRate;

  /// Meaningful signals behind the profile.
  final int signalCount;

  /// Too little history to claim a taste: callers say so and
  /// lean on fresh picks instead of pretending to know.
  bool get insufficientData => signalCount < 5;

  static const likeWeight = 10.0;
  static const likedArtistWeight = 4.0;
  static const completedWeight = 3.0;
  static const startedWeight = 1.0;
  static const acceptedWeight = 2.0;
  static const skippedWeight = -2.0;
  static const unlikedWeight = -4.0;
  static const rejectedWeight = -3.0;
  static const dislikedWeight = -20.0;
  static const dislikedArtistWeight = -8.0;

  static MusicProfile compute(Store store, Soda30Data data) {
    final songAffinity = <String, double>{};
    final artistAffinity = <String, double>{};
    void addSong(Song song, double w) {
      final key = identityKey(song);
      songAffinity[key] = (songAffinity[key] ?? 0) + w;
    }

    void addArtists(Song song, double w) {
      for (final artist in Api.splitArtists(song.artist)) {
        final key = soda30Norm(artist);
        if (key.isEmpty) continue;
        artistAffinity[key] = (artistAffinity[key] ?? 0) + w;
      }
    }

    var signals = 0;
    final likedArtists = <String>{};
    for (final song in store.liked) {
      addSong(song, likeWeight);
      addArtists(song, likedArtistWeight);
      likedArtists
          .addAll(Api.splitArtists(song.artist).map((a) => soda30Norm(a)));
      signals++;
    }
    // Historical plays: counts already cover every start, so
    // timed starts below only add what counts cannot know.
    final artistPlays = soda30ArtistPlays(store);
    artistPlays.forEach((artist, plays) {
      final key = soda30Norm(artist);
      artistAffinity[key] = (artistAffinity[key] ?? 0) + min(plays, 20) * 0.5;
    });
    signals += store.playCounts.values.fold<int>(0, (a, b) => a + b);

    final byId = <String, Song>{
      for (final song in soda30LibrarySongs(store)) song.id: song,
      ...store.playedSongs,
    };
    final buckets = List.filled(4, 0);
    final hours = List.filled(24, 0);
    final startedPerSong = <String, int>{};
    for (final event in data.events) {
      final song = byId[event.songId];
      switch (event.type) {
        case SodaEventType.trackStarted:
          buckets[event.at.hour < 6
              ? 0
              : event.at.hour < 12
                  ? 1
                  : event.at.hour < 18
                      ? 2
                      : 3]++;
          hours[event.at.hour]++;
          if (song != null && (store.playCounts[song.id] ?? 0) == 0) {
            final n = (startedPerSong[song.id] ?? 0) + 1;
            startedPerSong[song.id] = n;
            if (n <= 5) {
              addSong(song, startedWeight);
              addArtists(song, startedWeight * 0.5);
            }
          }
        case SodaEventType.trackCompleted:
          if (song != null) {
            addSong(song, completedWeight);
            addArtists(song, completedWeight * 0.5);
            signals++;
          }
        case SodaEventType.trackSkipped:
          if (song != null) {
            addSong(song, skippedWeight);
            addArtists(song, skippedWeight * 0.5);
            signals++;
          }
        case SodaEventType.liked:
          // Current likes already carry the strong weight;
          // the event only marks the artist a little more.
          if (song != null) addArtists(song, 1);
        case SodaEventType.unliked:
          if (song != null) {
            addSong(song, unlikedWeight);
            signals++;
          }
        case SodaEventType.disliked:
          if (song != null) {
            addSong(song, dislikedWeight);
            addArtists(song, dislikedArtistWeight);
            signals++;
          }
        case SodaEventType.recommendationAccepted:
          if (song != null) {
            addSong(song, acceptedWeight);
            addArtists(song, acceptedWeight * 0.5);
            signals++;
          }
        case SodaEventType.recommendationRejected:
          if (song != null) {
            addSong(song, rejectedWeight);
            addArtists(song, rejectedWeight * 0.5);
            signals++;
          }
        case SodaEventType.artistFollowed:
          // Songless event: source carries the artist name.
          final key = soda30Norm(event.source ?? '');
          if (key.isNotEmpty) {
            artistAffinity[key] = (artistAffinity[key] ?? 0) + 6;
            signals++;
          }
        case SodaEventType.artistUnfollowed:
          final key = soda30Norm(event.source ?? '');
          if (key.isNotEmpty) {
            artistAffinity[key] = (artistAffinity[key] ?? 0) - 6;
            signals++;
          }
        case SodaEventType.downloadCompleted:
          if (song != null) {
            addSong(song, 2);
            addArtists(song, 1);
            signals++;
          }
      }
    }
    // Dislikes recorded before events existed still count.
    for (final song in byId.values) {
      if (data.dislikedIds.contains(song.id) &&
          (songAffinity[identityKey(song)] ?? 0) > dislikedWeight) {
        addSong(song, dislikedWeight);
      }
    }
    for (final artist in data.dislikedArtists) {
      final key = soda30Norm(artist);
      artistAffinity[key] = (artistAffinity[key] ?? 0) + dislikedArtistWeight;
    }

    var activeHour = -1;
    var best = 0;
    for (var h = 0; h < 24; h++) {
      if (hours[h] > best) {
        best = hours[h];
        activeHour = h;
      }
    }
    final distinct = store.playCounts.values.where((n) => n > 0).length;
    final once = store.playCounts.values.where((n) => n == 1).length;
    return MusicProfile(
      songAffinity: songAffinity,
      artistAffinity: artistAffinity,
      artistPlays: artistPlays,
      likedArtists: likedArtists,
      hourBuckets: buckets,
      activeHour: activeHour,
      exploreRate: distinct == 0 ? 0 : once / distinct,
      signalCount: signals,
    );
  }

  double affinityOf(Song song) => songAffinity[identityKey(song)] ?? 0;

  /// Strongest artist affinity on the song, with that artist.
  (String, double) bestArtist(Song song) {
    var name = '';
    var value = double.negativeInfinity;
    for (final artist in Api.splitArtists(song.artist)) {
      final v = artistAffinity[soda30Norm(artist)] ?? 0;
      if (v > value) {
        value = v;
        name = artist.trim();
      }
    }
    return (name, value == double.negativeInfinity ? 0 : value);
  }
}

class ScoredPick {
  const ScoredPick(this.song, this.score, this.reason);
  final Song song;
  final double score;
  final String reason;
}

/// The one recommendation scorer: identity-deduped, negative
/// feedback filtered out, one artist capped so a list never
/// turns into a single-artist wall, and every pick carrying
/// the real reason it ranked where it did.
List<ScoredPick> recommendSongs({
  required List<Song> candidates,
  required Store store,
  required Soda30Data data,
  MusicProfile? profile,
  int take = 30,
  int maxPerArtist = 3,
  bool coldOnly = false,
  MoodDef? mood,
  Song? seed,
}) {
  final taste = profile ?? MusicProfile.compute(store, data);
  final likedIds = store.liked.map((s) => s.id).toSet();
  final seedArtists = seed == null
      ? const <String>{}
      : Api.splitArtists(seed.artist).map(soda30Norm).toSet();
  final scored = <ScoredPick>[];
  for (final song in soda30Dedupe(candidates)) {
    if (data.isDisliked(song)) continue;
    if (seed != null && sameIdentity(song, seed)) continue;
    final own = taste.affinityOf(song);
    // Repeated skips or a dislike: stop offering it.
    if (own <= MusicProfile.unlikedWeight) continue;
    final plays = store.playCounts[song.id] ?? 0;
    if (coldOnly && (plays > 0 || likedIds.contains(song.id))) continue;
    final (artistName, artistScore) = taste.bestArtist(song);
    final artistPlays = taste.artistPlays[artistName] ?? 0;
    final likedArtist = Api.splitArtists(song.artist)
        .any((a) => taste.likedArtists.contains(soda30Norm(a)));
    final sameSeedArtist = seed != null &&
        Api.splitArtists(song.artist).map(soda30Norm).any(seedArtists.contains);
    final sameSeedAlbum =
        seed != null && seed.album.isNotEmpty && song.album == seed.album;
    var score = artistScore + own;
    if (plays == 0) score += 3;
    if (plays >= 5) score -= plays.toDouble();
    if (likedIds.contains(song.id)) score -= 8;
    if (sameSeedArtist) score += 6;
    if (sameSeedAlbum) score += 4;
    if (mood != null) score += mood.fitsLocal(song) ? 2 : -2;
    final reason = sameSeedArtist
        ? '同为 ${seed.artist} 的歌'
        : sameSeedAlbum
            ? '出自同一张专辑《${seed.album}》'
            : artistPlays > 0
                ? '因为你常听 $artistName（$artistPlays 次）'
                : likedArtist
                    ? '来自你喜欢的歌手'
                    : mood != null && mood.fitsLocal(song)
                        ? '合「${mood.name}」的心情'
                        : plays == 0
                            ? (taste.insufficientData
                                ? '还没听过的新歌'
                                : '还没听过，按你的口味挑的')
                            : '和你最近听的歌相近';
    scored.add(ScoredPick(song, score, reason));
  }
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.song.name.compareTo(b.song.name);
  });
  final perArtist = <String, int>{};
  final out = <ScoredPick>[];
  for (final pick in scored) {
    final artists = Api.splitArtists(pick.song.artist);
    final key = soda30Norm(artists.isEmpty ? pick.song.artist : artists.first);
    final n = perArtist[key] ?? 0;
    if (n >= maxPerArtist) continue;
    perArtist[key] = n + 1;
    out.add(pick);
    if (out.length >= take) break;
  }
  return out;
}

// --------------------------- discovery -------------------------------------

class DiscoveryPick {
  const DiscoveryPick(this.song, this.reason);
  final Song song;
  final String reason;
}

abstract final class DiscoveryEngine {
  /// Ranks fresh candidates through the shared profile
  /// scorer: identity-deduped, negative feedback filtered,
  /// one artist capped, each pick with its real reason.
  static List<DiscoveryPick> rank({
    required List<Song> candidates,
    required Store store,
    required Soda30Data data,
    int take = 30,
    bool coldOnly = false,
  }) =>
      [
        for (final pick in recommendSongs(
          candidates: candidates,
          store: store,
          data: data,
          take: take,
          coldOnly: coldOnly,
        ))
          DiscoveryPick(pick.song, pick.reason),
      ];

  /// Similar to a seed song, scored by the same profile with
  /// a same-artist / same-album lift; the seed recording
  /// itself (any line) and disliked entries are excluded.
  static List<DiscoveryPick> similar({
    required Song seed,
    required List<Song> candidates,
    required Soda30Data data,
    Store? store,
    int take = 30,
  }) =>
      [
        for (final pick in recommendSongs(
          candidates: candidates,
          store: store ?? Store(),
          data: data,
          take: take,
          maxPerArtist: take,
          seed: seed,
        ))
          DiscoveryPick(pick.song, pick.reason),
      ];
}

// ------------------------------ radio --------------------------------------

enum RadioKind { mine, similar, artist, album, style, mood }

extension RadioKindName on RadioKind {
  String get label => switch (this) {
        RadioKind.mine => '我的电台',
        RadioKind.similar => '相似电台',
        RadioKind.artist => '歌手电台',
        RadioKind.album => '专辑电台',
        RadioKind.style => '风格电台',
        RadioKind.mood => '心情电台',
      };
}

/// Finite-window radio queue: keeps a bounded lookahead, refills
/// from fresh candidates when it runs low, and remembers the
/// queue that was playing before radio started so exiting can
/// restore it.
class RadioSession {
  RadioSession({this.windowSize = 20, this.refillBelow = 5});
  final int windowSize;
  final int refillBelow;
  final List<Song> window = [];
  final Set<String> playedIds = {};
  List<Song> previousQueue = [];
  int previousIndex = -1;
  bool active = false;

  void start(List<Song> songs,
      {required List<Song> currentQueue, required int currentIndex}) {
    previousQueue = List.of(currentQueue);
    previousIndex = currentIndex;
    window
      ..clear()
      ..addAll(soda30Dedupe(songs).take(windowSize));
    playedIds.clear();
    active = window.isNotEmpty;
  }

  bool needsRefill(int currentIndex) =>
      active && window.length - currentIndex - 1 < refillBelow;

  /// Adds fresh songs not already in the window or played in this
  /// session. Returns how many were added.
  int refill(List<Song> candidates) {
    final known = {...window.map((s) => s.id), ...playedIds};
    var added = 0;
    for (final song in soda30Dedupe(candidates)) {
      if (known.contains(song.id)) continue;
      if (window.any((kept) => sameIdentity(kept, song))) continue;
      window.add(song);
      known.add(song.id);
      added++;
      if (window.length >= windowSize + refillBelow * 2) break;
    }
    return added;
  }

  void markPlayed(Song song) => playedIds.add(song.id);

  bool remove(Song song) {
    final before = window.length;
    window.removeWhere((s) => s.id == song.id);
    playedIds.add(song.id);
    return window.length != before;
  }

  void regenerate(List<Song> songs, {Song? keepCurrent}) {
    final fresh = soda30Dedupe(songs)
        .where((s) => s.id != keepCurrent?.id)
        .take(windowSize)
        .toList();
    window
      ..clear()
      ..addAll([if (keepCurrent != null) keepCurrent, ...fresh]);
    playedIds.clear();
    if (keepCurrent != null) playedIds.add(keepCurrent.id);
    active = window.isNotEmpty;
  }

  /// The queue to restore on exit, or null when there was none.
  (List<Song>, int)? exitRestore() {
    active = false;
    if (previousQueue.isEmpty) return null;
    final index = previousIndex.clamp(0, previousQueue.length - 1);
    return (List.of(previousQueue), index);
  }
}

// ------------------------------- mood --------------------------------------

class MoodDef {
  const MoodDef(this.name, this.detail, this.keyword, this.icon,
      {this.minMinutes = 0, this.maxMinutes = 0});
  final String name;
  final String detail;
  final String keyword;
  final IconData icon;
  final int minMinutes;
  final int maxMinutes;

  bool fitsLocal(Song song) {
    if (song.durationMS <= 0) return true;
    final minutes = song.durationMS / 60000;
    if (minMinutes > 0 && minutes < minMinutes) return false;
    if (maxMinutes > 0 && minutes > maxMinutes) return false;
    return true;
  }
}

const soda30Moods = <MoodDef>[
  MoodDef('清晨', '轻快开场，慢慢醒来', '清晨 轻音乐', CupertinoIcons.sunrise_fill),
  MoodDef('专注', '少打扰，陪你做事', '专注 纯音乐', CupertinoIcons.scope, minMinutes: 2),
  MoodDef('运动', '节奏拉满，跟着动', '运动 节奏', CupertinoIcons.bolt_fill),
  MoodDef('夜晚', '安静收尾，适合夜听', '夜晚 安静', CupertinoIcons.moon_fill),
  MoodDef('放松', '松一口气，慢下来', '放松 舒缓', CupertinoIcons.leaf_arrow_circlepath),
  MoodDef('通勤', '路上听，不无聊', '通勤 流行', CupertinoIcons.tram_fill),
  MoodDef('学习', '背景音，不抢注意力', '学习 背景音乐', CupertinoIcons.book_fill,
      minMinutes: 2),
  MoodDef('派对', '热闹一点，全场一起', '派对 热门', CupertinoIcons.sparkles),
];

const soda30Styles = ['流行', '摇滚', '民谣', '电子', '爵士', '古典', '说唱', '国风'];

// ------------------------------ DNA ----------------------------------------

class DnaProfile {
  const DnaProfile({
    required this.totalPlays,
    required this.distinctSongs,
    required this.distinctArtists,
    required this.topArtists,
    required this.topShare,
    required this.repeatRate,
    required this.exploreRate,
    required this.likedRatio,
    required this.avgMinutes,
    required this.activeHour,
    required this.traits,
  });
  final int totalPlays;
  final int distinctSongs;
  final int distinctArtists;
  final List<MapEntry<String, int>> topArtists;

  /// Share of all plays taken by the top artist, 0..1.
  final double topShare;

  /// Plays beyond the first per song, as a share of all plays.
  final double repeatRate;

  /// Songs played exactly once, as a share of distinct songs.
  final double exploreRate;
  final double likedRatio;
  final double avgMinutes;

  /// Most common listening hour from timed events, -1 when the
  /// timed record is still empty.
  final int activeHour;
  final List<String> traits;

  bool get hasData => totalPlays > 0;

  static DnaProfile compute(Store store, Soda30Data data) {
    final total = store.playCounts.values.fold<int>(0, (a, b) => a + b);
    final distinct = store.playCounts.values.where((n) => n > 0).length;
    final artistPlays = soda30ArtistPlays(store);
    final top = soda30Ranked(artistPlays, take: 5);
    final topShare = total == 0 || top.isEmpty ? 0.0 : top.first.value / total;
    final repeatRate = total == 0 ? 0.0 : (total - distinct) / total;
    final once = store.playCounts.values.where((n) => n == 1).length;
    final exploreRate = distinct == 0 ? 0.0 : once / distinct;
    final likedRatio =
        distinct == 0 ? 0.0 : store.liked.length / max(distinct, 1);
    var durationSum = 0;
    var durationCount = 0;
    store.playCounts.forEach((id, n) {
      final song = store.playedSongs[id];
      if (song != null && song.durationMS > 0 && n > 0) {
        durationSum += song.durationMS * n;
        durationCount += n;
      }
    });
    final avgMinutes =
        durationCount == 0 ? 0.0 : durationSum / durationCount / 60000;
    final hours = List.filled(24, 0);
    for (final e in data.playEvents) {
      hours[e.at.hour]++;
    }
    var activeHour = -1;
    var best = 0;
    for (var h = 0; h < 24; h++) {
      if (hours[h] > best) {
        best = hours[h];
        activeHour = h;
      }
    }
    final traits = <String>[
      if (total == 0)
        '还没有播放记录，听几首歌后这里会长出你的画像。'
      else ...[
        if (top.isNotEmpty && topShare >= 0.35)
          '专一型：${top.first.key} 占了你 ${(topShare * 100).round()}% 的播放。'
        else if (artistPlays.length >= 20)
          '广听型：已经听过 ${artistPlays.length} 位歌手，不容易被单一风格绑住。'
        else
          '均衡型：常听歌手比较集中，也在慢慢往外听。',
        if (repeatRate >= 0.6)
          '循环型：大部分播放都是回头再听喜欢的歌。'
        else if (exploreRate >= 0.5)
          '探索型：过半的歌只听过一次，一直在找新歌。'
        else
          '新旧搭配：新歌和老歌都在听。',
        if (avgMinutes > 0) '常听时长约 ${avgMinutes.toStringAsFixed(1)} 分钟一首。',
        if (activeHour >= 0) '最常在 $activeHour 点左右听歌。',
      ],
    ];
    return DnaProfile(
      totalPlays: total,
      distinctSongs: distinct,
      distinctArtists: artistPlays.length,
      topArtists: top,
      topShare: topShare,
      repeatRate: repeatRate,
      exploreRate: exploreRate,
      likedRatio: likedRatio.clamp(0.0, 1.0).toDouble(),
      avgMinutes: avgMinutes,
      activeHour: activeHour,
      traits: traits,
    );
  }
}

// ---------------------------- memories -------------------------------------

class MemoryShelf {
  const MemoryShelf(this.title, this.detail, this.songs);
  final String title;
  final String detail;
  final List<Song> songs;
}

abstract final class MemoriesEngine {
  /// Shelves built only from timed events and first-played stamps.
  /// Songs played before timed recording existed have counts but
  /// no dates, so they never appear with an invented date.
  static List<MemoryShelf> shelves(Store store, Soda30Data data, DateTime now) {
    Song? byId(String id) => store.playedSongs[id];
    List<Song> rankedSongs(Iterable<PlayEvent> events, {int take = 10}) {
      final counts = <String, int>{};
      for (final e in events) {
        counts[e.songId] = (counts[e.songId] ?? 0) + 1;
      }
      return [
        for (final entry in soda30Ranked(counts, take: take))
          if (byId(entry.key) case final song?) song,
      ];
    }

    final shelves = <MemoryShelf>[];
    final lastWeek = data.playEvents
        .where((e) => now.difference(e.at).inDays < 7 && !e.at.isAfter(now));
    final weekSongs = rankedSongs(lastWeek);
    if (weekSongs.isNotEmpty) {
      shelves.add(MemoryShelf('最近一周', '按带时间的播放记录统计', weekSongs));
    }
    final lastMonth = data.playEvents
        .where((e) => now.difference(e.at).inDays < 30 && !e.at.isAfter(now));
    final monthSongs = rankedSongs(lastMonth);
    if (monthSongs.isNotEmpty) {
      shelves.add(MemoryShelf('最近一月', '按带时间的播放记录统计', monthSongs));
    }
    final sameDay = data.playEvents.where((e) =>
        e.at.month == now.month && e.at.day == now.day && e.at.year < now.year);
    final sameDaySongs = rankedSongs(sameDay);
    if (sameDaySongs.isNotEmpty) {
      shelves.add(MemoryShelf('往年今日', '以前的今天听过的歌', sameDaySongs));
    }
    final anniversaries = <Song>[];
    data.firstPlayedMs.forEach((id, ms) {
      final first = DateTime.fromMillisecondsSinceEpoch(ms);
      if (first.month == now.month &&
          first.day == now.day &&
          first.year < now.year) {
        final song = byId(id);
        if (song != null) anniversaries.add(song);
      }
    });
    if (anniversaries.isNotEmpty) {
      shelves.add(
          MemoryShelf('初听纪念日', '往年的今天第一次听到的歌', soda30Dedupe(anniversaries)));
    }
    // Long-unplayed: known songs whose last timed play is old, or
    // that have counts but never entered the recent list lately.
    final lastPlayed = <String, int>{};
    for (final e in data.playEvents) {
      lastPlayed[e.songId] = max(lastPlayed[e.songId] ?? 0, e.atMs);
    }
    final recentIds = store.recent.map((s) => s.id).toSet();
    final stale = <(Song, int)>[];
    store.playCounts.forEach((id, n) {
      final song = byId(id);
      if (song == null || n <= 0 || recentIds.contains(id)) return;
      final last = lastPlayed[id];
      if (last != null &&
          now.millisecondsSinceEpoch - last < 30 * 24 * 3600 * 1000) {
        return;
      }
      stale.add((song, n));
    });
    stale.sort((a, b) => b.$2.compareTo(a.$2));
    if (stale.isNotEmpty) {
      shelves.add(MemoryShelf(
        '久未播放',
        '以前常听、最近没再打开的歌',
        [for (final s in stale.take(10)) s.$1],
      ));
    }
    return shelves;
  }
}

// -------------------------- music intelligence -----------------------------

class InsightReport {
  const InsightReport({
    required this.last7,
    required this.prev7,
    required this.hourBuckets,
    required this.weekdayCounts,
    required this.topSongs,
    required this.topArtists,
    required this.topAlbums,
    required this.timedPlays,
  });
  final int last7;
  final int prev7;

  /// 凌晨 / 上午 / 下午 / 晚上 from timed events.
  final List<int> hourBuckets;

  /// Monday..Sunday from timed events.
  final List<int> weekdayCounts;
  final List<MapEntry<Song, int>> topSongs;
  final List<MapEntry<String, int>> topArtists;
  final List<MapEntry<String, int>> topAlbums;
  final int timedPlays;

  double? get trendRatio => prev7 == 0 ? null : (last7 - prev7) / prev7;
}

abstract final class InsightEngine {
  static InsightReport compute(Store store, Soda30Data data, DateTime now) {
    var last7 = 0;
    var prev7 = 0;
    final buckets = List.filled(4, 0);
    final weekdays = List.filled(7, 0);
    for (final e in data.playEvents) {
      final days = now.difference(e.at).inDays;
      if (!e.at.isAfter(now) && days < 7) {
        last7++;
      } else if (!e.at.isAfter(now) && days < 14) {
        prev7++;
      }
      final h = e.at.hour;
      buckets[h < 6
          ? 0
          : h < 12
              ? 1
              : h < 18
                  ? 2
                  : 3]++;
      weekdays[e.at.weekday - 1]++;
    }
    final songEntries = <MapEntry<Song, int>>[];
    final albumCounts = <String, int>{};
    store.playCounts.forEach((id, n) {
      final song = store.playedSongs[id];
      if (song == null || n <= 0) return;
      songEntries.add(MapEntry(song, n));
      if (song.album.trim().isNotEmpty) {
        albumCounts[song.album.trim()] =
            (albumCounts[song.album.trim()] ?? 0) + n;
      }
    });
    songEntries.sort((a, b) => b.value.compareTo(a.value));
    return InsightReport(
      last7: last7,
      prev7: prev7,
      hourBuckets: buckets,
      weekdayCounts: weekdays,
      topSongs: songEntries.take(10).toList(),
      topArtists: soda30Ranked(soda30ArtistPlays(store)),
      topAlbums: soda30Ranked(albumCounts),
      timedPlays: data.playEvents.length,
    );
  }
}

// --------------------------- smart library ---------------------------------

enum LibrarySort { recent, name, artist, plays, duration }

extension LibrarySortName on LibrarySort {
  String get label => switch (this) {
        LibrarySort.recent => '最近加入',
        LibrarySort.name => '歌名',
        LibrarySort.artist => '歌手',
        LibrarySort.plays => '播放次数',
        LibrarySort.duration => '时长',
      };
}

abstract final class SmartLibraryEngine {
  static List<Song> filterSort(
    List<Song> songs, {
    required Store store,
    String query = '',
    LibrarySort sort = LibrarySort.recent,
    bool likedOnly = false,
    bool downloadedOnly = false,
    bool missingCoverOnly = false,
  }) {
    final likedIds = store.liked.map((s) => s.id).toSet();
    final downloadedIds = store.downloads.map((s) => s.id).toSet();
    final q = soda30Norm(query);
    final out = songs.where((song) {
      if (likedOnly && !likedIds.contains(song.id)) return false;
      if (downloadedOnly && !downloadedIds.contains(song.id)) return false;
      if (missingCoverOnly && (song.cover?.isNotEmpty ?? false)) return false;
      if (q.isNotEmpty &&
          !soda30Norm('${song.name}${song.artist}${song.album}').contains(q)) {
        return false;
      }
      return true;
    }).toList();
    switch (sort) {
      case LibrarySort.recent:
        break;
      case LibrarySort.name:
        out.sort((a, b) => a.name.compareTo(b.name));
      case LibrarySort.artist:
        out.sort((a, b) => a.artist.compareTo(b.artist));
      case LibrarySort.plays:
        out.sort((a, b) => (store.playCounts[b.id] ?? 0)
            .compareTo(store.playCounts[a.id] ?? 0));
      case LibrarySort.duration:
        out.sort((a, b) => b.durationMS.compareTo(a.durationMS));
    }
    return out;
  }

  static Map<String, List<Song>> groupByArtist(List<Song> songs) {
    final groups = <String, List<Song>>{};
    for (final song in songs) {
      final artists = Api.splitArtists(song.artist);
      final key = artists.isEmpty ? '未知歌手' : artists.first.trim();
      groups.putIfAbsent(key.isEmpty ? '未知歌手' : key, () => []).add(song);
    }
    return groups;
  }

  static Map<String, List<Song>> groupByAlbum(List<Song> songs) {
    final groups = <String, List<Song>>{};
    for (final song in songs) {
      final key = song.album.trim().isEmpty ? '未知专辑' : song.album.trim();
      groups.putIfAbsent(key, () => []).add(song);
    }
    return groups;
  }

  /// Same normalized title + artist held more than once (for
  /// example on two lines). Groups of one are not duplicates.
  static List<List<Song>> duplicates(List<Song> songs) {
    final groups = <String, List<Song>>{};
    for (final song in songs) {
      groups.putIfAbsent(soda30SongKey(song), () => []).add(song);
    }
    final out = groups.values.where((g) => g.length > 1).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return out;
  }

  static List<Song> missingCover(List<Song> songs) =>
      songs.where((s) => s.cover == null || s.cover!.isEmpty).toList();

  /// Evaluates a smart rule against the current library; called
  /// fresh on every open so the playlist is always current.
  static List<Song> evaluateRule(SmartRule rule, Store store) {
    final all = soda30LibrarySongs(store);
    final likedIds = store.liked.map((s) => s.id).toSet();
    final downloadedIds = store.downloads.map((s) => s.id).toSet();
    final needle = soda30Norm(rule.artistContains);
    return all.where((song) {
      if (needle.isNotEmpty && !soda30Norm(song.artist).contains(needle)) {
        return false;
      }
      if ((store.playCounts[song.id] ?? 0) < rule.minPlays) return false;
      if (rule.likedOnly && !likedIds.contains(song.id)) return false;
      if (rule.downloadedOnly && !downloadedIds.contains(song.id)) {
        return false;
      }
      if (rule.missingCoverOnly && (song.cover?.isNotEmpty ?? false)) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) =>
          (store.playCounts[b.id] ?? 0).compareTo(store.playCounts[a.id] ?? 0));
  }
}

// ------------------------------ backup -------------------------------------

class BackupPreview {
  const BackupPreview({
    required this.ok,
    required this.problems,
    required this.version,
    required this.exportedAt,
    required this.liked,
    required this.recent,
    required this.playlists,
    required this.playlistSongs,
    required this.newLiked,
    required this.newPlaylists,
    required this.checksumOk,
  });
  final bool ok;
  final List<String> problems;
  final int version;
  final String exportedAt;
  final int liked;
  final int recent;
  final int playlists;
  final int playlistSongs;
  final int newLiked;
  final int newPlaylists;

  /// Null when the file carries no checksum (older export).
  final bool? checksumOk;
}

abstract final class Backup30 {
  static String checksum(String payload) => _stableHash(payload);

  /// Enhanced export: library + premium state, with a checksum
  /// over the payload so a truncated or edited file is caught
  /// before anything is merged.
  static String exportJson(Store store, Soda30Data data) {
    Map<String, dynamic> clean(Song s) => s.toJson()..remove('localPath');
    final payload = <String, dynamic>{
      'app': 'Soda',
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'liked': store.liked.map(clean).toList(),
      'recent': store.recent.map(clean).toList(),
      'playlists': store.playlists
          .map((p) => {
                'id': p.id,
                'name': p.name,
                'songs': p.songs.map(clean).toList(),
              })
          .toList(),
      'playCounts': store.playCounts,
      'playedSongs': store.playedSongs.map((k, v) => MapEntry(k, clean(v))),
      'favoriteArtists': store.favoriteArtists.map((a) => a.toJson()).toList(),
      'favoriteAlbums': store.favoriteAlbums.map((a) => a.toJson()).toList(),
      'favoritePlaylists':
          store.favoritePlaylists.map((a) => a.toJson()).toList(),
      'premium': data.toJson(),
    };
    final encodedPayload = jsonEncode(payload);
    return jsonEncode({...payload, 'checksum': checksum(encodedPayload)});
  }

  static Map<String, dynamic>? _decode(String text, List<String> problems) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        problems.add('文件内容不是备份格式');
        return null;
      }
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      problems.add('文件损坏或不是文本备份，无法读取');
      return null;
    }
  }

  static List<Song> _songs(dynamic v, List<String> problems, String field) {
    if (v == null) return const [];
    if (v is! List) {
      problems.add('「$field」格式不对');
      return const [];
    }
    final out = <Song>[];
    for (final e in v) {
      if (e is Map) {
        final song = Song.fromJson(Map<String, dynamic>.from(e))
          ..localPath = null;
        if (song.name.isNotEmpty) out.add(song);
      }
    }
    return out;
  }

  /// Validates a backup and previews what merging it would add,
  /// without touching the library.
  static BackupPreview preview(String text, Store store) {
    final problems = <String>[];
    final j = _decode(text, problems);
    if (j == null) {
      return BackupPreview(
        ok: false,
        problems: problems,
        version: 0,
        exportedAt: '',
        liked: 0,
        recent: 0,
        playlists: 0,
        playlistSongs: 0,
        newLiked: 0,
        newPlaylists: 0,
        checksumOk: null,
      );
    }
    if (j['app'] != 'Soda' &&
        !j.containsKey('liked') &&
        !j.containsKey('playlists')) {
      problems.add('这不是 Soda 的备份文件');
    }
    bool? checksumOk;
    if (j['checksum'] is String) {
      final payload = Map<String, dynamic>.from(j)..remove('checksum');
      checksumOk = checksum(jsonEncode(payload)) == j['checksum'];
      if (!checksumOk) problems.add('校验未通过，文件可能已损坏或被改动');
    }
    final liked = _songs(j['liked'], problems, '我喜欢');
    final recent = _songs(j['recent'], problems, '最近播放');
    var playlistCount = 0;
    var playlistSongs = 0;
    var newPlaylists = 0;
    if (j['playlists'] is List) {
      for (final raw in j['playlists'] as List) {
        if (raw is! Map) continue;
        playlistCount++;
        final songs = _songs(raw['songs'], problems, '歌单歌曲');
        playlistSongs += songs.length;
        final id = raw['id'];
        if (!store.playlists.any((p) => p.id == id)) newPlaylists++;
      }
    } else if (j['playlists'] != null) {
      problems.add('「歌单」格式不对');
    }
    final likedIds = store.liked.map((s) => s.id).toSet();
    final newLiked = liked.where((s) => !likedIds.contains(s.id)).length;
    return BackupPreview(
      ok: problems.isEmpty,
      problems: problems,
      version: j['version'] is num ? (j['version'] as num).toInt() : 1,
      exportedAt: j['exportedAt'] is String ? j['exportedAt'] as String : '',
      liked: liked.length,
      recent: recent.length,
      playlists: playlistCount,
      playlistSongs: playlistSongs,
      newLiked: newLiked,
      newPlaylists: newPlaylists,
      checksumOk: checksumOk,
    );
  }

  /// Merge import: adds what is missing, keeps the higher play
  /// count, never overwrites or deletes existing data. Returns a
  /// human summary. Caller must preview first.
  static String merge(String text, Store store, Soda30Data data) {
    final problems = <String>[];
    final j = _decode(text, problems);
    if (j == null) throw const FormatException('不是备份文件');
    final liked = _songs(j['liked'], problems, '我喜欢');
    final recent = _songs(j['recent'], problems, '最近播放');
    var addedLiked = 0;
    for (final song in liked) {
      if (!store.liked.any((s) => s.id == song.id)) {
        store.liked.add(song);
        addedLiked++;
      }
    }
    for (final song in recent) {
      if (!store.recent.any((s) => s.id == song.id)) store.recent.add(song);
    }
    if (j['playCounts'] is Map) {
      (j['playCounts'] as Map).forEach((k, v) {
        if (v is num && v.toInt() > (store.playCounts['$k'] ?? 0)) {
          store.playCounts['$k'] = v.toInt();
        }
      });
    }
    if (j['playedSongs'] is Map) {
      (j['playedSongs'] as Map).forEach((k, v) {
        if (v is Map) {
          store.playedSongs.putIfAbsent(
            '$k',
            () => Song.fromJson(Map<String, dynamic>.from(v))..localPath = null,
          );
        }
      });
    }
    var addedPlaylists = 0;
    if (j['playlists'] is List) {
      for (final raw in j['playlists'] as List) {
        if (raw is! Map) continue;
        final incoming = Playlist.fromJson(Map<String, dynamic>.from(raw));
        for (final s in incoming.songs) {
          s.localPath = null;
        }
        final existing =
            store.playlists.where((p) => p.id == incoming.id).firstOrNull;
        if (existing == null) {
          store.playlists.add(incoming);
          addedPlaylists++;
        } else {
          for (final song in incoming.songs) {
            if (!existing.songs.any((s) => s.id == song.id)) {
              existing.songs.add(song);
            }
          }
        }
      }
    }
    List<T> catalog<T>(dynamic v, T Function(Map<String, dynamic>) parse) {
      if (v is! List) return const [];
      return [
        for (final e in v)
          if (e is Map) parse(Map<String, dynamic>.from(e)),
      ];
    }

    for (final artist in catalog(j['favoriteArtists'], ArtistItem.fromJson)) {
      if (artist.id.isNotEmpty && !store.isFavoriteArtist(artist)) {
        store.favoriteArtists.add(artist);
      }
    }
    for (final album in catalog(j['favoriteAlbums'], AlbumItem.fromJson)) {
      if (album.id.isNotEmpty && !store.isFavoriteAlbum(album)) {
        store.favoriteAlbums.add(album);
      }
    }
    for (final item in catalog(j['favoritePlaylists'], PlaylistItem.fromJson)) {
      if (item.id.isNotEmpty && !store.isFavoritePlaylist(item)) {
        store.favoritePlaylists.add(item);
      }
    }
    if (j['premium'] is Map) {
      final incoming = Soda30Data.fresh()..applyJson(j['premium']);
      data.dislikedIds.addAll(incoming.dislikedIds);
      data.dislikedArtists.addAll(incoming.dislikedArtists);
      String eventKey(PlayEvent e) =>
          e.eventId ?? '${e.type}@${e.songId}@${e.atMs}';
      final knownEvents = data.events.map(eventKey).toSet();
      for (final e in incoming.events) {
        if (knownEvents.add(eventKey(e))) data.events.add(e);
      }
      data.events.sort((a, b) => a.atMs.compareTo(b.atMs));
      if (data.events.length > Soda30Data.maxEvents) {
        data.events.removeRange(0, data.events.length - Soda30Data.maxEvents);
      }
      incoming.firstPlayedMs.forEach((id, ms) {
        final current = data.firstPlayedMs[id];
        if (current == null || ms < current) data.firstPlayedMs[id] = ms;
      });
      for (final preset in incoming.customEqPresets) {
        if (!data.customEqPresets.any((p) => p.name == preset.name)) {
          data.customEqPresets.add(preset);
        }
      }
      for (final rule in incoming.smartRules) {
        if (!data.smartRules.any((r) => r.name == rule.name)) {
          data.smartRules.add(rule);
        }
      }
      data.favoriteMoods.addAll(incoming.favoriteMoods);
      for (final entry in incoming.radioHistory.reversed) {
        if (!data.radioHistory
            .any((e) => e.kind == entry.kind && e.seed == entry.seed)) {
          data.radioHistory.insert(0, entry);
        }
      }
      if (data.radioHistory.length > 20) {
        data.radioHistory.removeRange(20, data.radioHistory.length);
      }
      data.save();
    }
    store.save();
    return '已合并：新增喜欢 $addedLiked 首、新歌单 $addedPlaylists 个，原有数据未覆盖';
  }
}

// --------------------------- EQ preset codec -------------------------------

abstract final class EqPresetCodec {
  static String encode(CustomEqPreset preset) => jsonEncode({
        'app': 'Soda',
        'kind': 'eq-preset',
        'name': preset.name,
        'gains': preset.gains,
      });

  static CustomEqPreset? decode(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      return CustomEqPreset.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }
}

// --------------------------- visualizer math -------------------------------

enum VisualizerEffect { bars, wave, ring, particles, halo, minimal }

extension VisualizerEffectName on VisualizerEffect {
  String get label => switch (this) {
        VisualizerEffect.bars => '律动柱',
        VisualizerEffect.wave => '波形线',
        VisualizerEffect.ring => '环形',
        VisualizerEffect.particles => '粒子',
        VisualizerEffect.halo => '封面光晕',
        VisualizerEffect.minimal => '极简线条',
      };
}

abstract final class VisualizerMath {
  static const bandCount = 24;

  /// Target band levels from real playback facts only: elapsed
  /// position, whether a lyric line is being sung right now and
  /// how far through it we are, output volume, speed and the
  /// user's own EQ gains shaping each band. Paused means silence:
  /// every target is zero. This is a rhythm preview, not a
  /// spectrum, and the UI labels it that way.
  static List<double> targetLevels({
    required double positionSeconds,
    required bool playing,
    required double lyricProgress,
    required bool singing,
    required double volume,
    required double speed,
    required List<double> eqGains,
  }) {
    if (!playing) return List.filled(bandCount, 0);
    final envelope = (singing ? 0.75 + 0.25 * sin(lyricProgress * pi) : 0.35) *
        volume.clamp(0.0, 1.0) *
        speed.clamp(0.5, 2.0);
    return List.generate(bandCount, (band) {
      final t = positionSeconds;
      final wave = 0.55 +
          0.28 * sin(t * (2.1 + band * 0.37) + band * 1.7) +
          0.17 * sin(t * (5.3 + band * 0.11) + band * 0.6);
      final eqIndex = min(band * 5 ~/ bandCount, 4);
      final eqGain = eqIndex < eqGains.length ? eqGains[eqIndex] : 0.0;
      final eqShape = 1 + eqGain.clamp(-12.0, 12.0) / 24;
      return (wave * envelope * eqShape).clamp(0.0, 1.0).toDouble();
    });
  }

  /// Attack/release smoothing so bars rise fast and fall gently;
  /// frame-rate independent through [dtSeconds].
  static List<double> smooth(
      List<double> previous, List<double> target, double dtSeconds) {
    final attack = 1 - exp(-dtSeconds * 18);
    final release = 1 - exp(-dtSeconds * 5);
    return List.generate(target.length, (i) {
      final prev = i < previous.length ? previous[i] : 0.0;
      final rate = target[i] > prev ? attack : release;
      return prev + (target[i] - prev) * rate;
    });
  }
}

// --------------------------- shared UI -------------------------------------

Widget soda30Note(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.45,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );

Widget soda30SongRows(
  BuildContext context, {
  required List<Song> songs,
  required Store store,
  required PlayerCtl player,
  List<String>? reasons,
  void Function(Song song)? onDislike,
  void Function(Song song)? onTapSong,
  String source = 'soda',
}) {
  return Column(
    children: [
      for (var i = 0; i < songs.length; i++) ...[
        SongRow(
          song: songs[i],
          playing: player.current?.id == songs[i].id,
          equalizerPlaying: player.playing,
          liked: store.isLiked(songs[i]),
          onLike: () => store.toggleLiked(songs[i]),
          onTap: () {
            onTapSong?.call(songs[i]);
            player.playQueue(songs, i, source: source);
          },
          trailing: onDislike == null
              ? null
              : IconButton(
                  tooltip: '不喜欢，减少这类推荐',
                  icon: Icon(
                    CupertinoIcons.hand_thumbsdown,
                    size: 17,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  onPressed: () => onDislike(songs[i]),
                ),
        ),
        if (reasons != null && i < reasons.length)
          Padding(
            padding: const EdgeInsets.fromLTRB(82, 0, 20, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                reasons[i],
                style: TextStyle(
                  fontSize: 12,
                  color: context.sodaAccent,
                ),
              ),
            ),
          ),
      ],
    ],
  );
}

Future<List<Song>> soda30SearchMerged(List<String> keywords) async {
  final groups = await Future.wait([
    for (final kw in keywords) Api.search(kw).catchError((_) => <Song>[]),
  ]);
  return soda30Dedupe(groups.expand((g) => g));
}

// --------------------------- Soda home / hub -------------------------------

/// One Soda entry card: title, detail, icon, destination page.
/// Shared by the Soda home tab and the full hub page so the two
/// never drift apart.
typedef SodaEntry = (String, String, IconData, Widget);

List<SodaEntry> sodaEntries(Store store, PlayerCtl player) => <SodaEntry>[
  (
    'Soda Now',
    '正在播放、今日与常听，一眼看清',
    CupertinoIcons.play_circle_fill,
    SodaNowPage(store: store, player: player),
  ),
  (
    '智能发现',
    '每日、新歌、相似、当前延伸、探索',
    CupertinoIcons.sparkles,
    DiscoveryPage(store: store, player: player),
  ),
  (
    '电台',
    '我的、相似、歌手、专辑、风格、心情',
    CupertinoIcons.dot_radiowaves_left_right,
    RadioPage(store: store, player: player),
  ),
  (
    '心情',
    '八种心情，一键开听',
    CupertinoIcons.heart_circle_fill,
    MoodPage(store: store, player: player),
  ),
  (
    '律动可视化',
    '六种效果，随播放律动',
    CupertinoIcons.waveform,
    VisualizerPage(store: store, player: player),
  ),
  (
    '音乐 DNA',
    '你的听歌画像',
    CupertinoIcons.chart_pie_fill,
    DnaPage(store: store, player: player),
  ),
  (
    '回忆',
    '最近一周、往年今日、久未播放',
    CupertinoIcons.clock_fill,
    MemoriesPage(store: store, player: player),
  ),
  (
    '听歌洞察',
    '趋势、时段与排行',
    CupertinoIcons.chart_bar_fill,
    InsightPage(store: store, player: player),
  ),
  (
    '音频实验室',
    '音频信息、均衡器预设与诊断',
    CupertinoIcons.slider_horizontal_3,
    AudioLabPage(store: store, player: player),
  ),
  (
    '智能资料库',
    '歌手专辑视图、重复与智能歌单',
    CupertinoIcons.music_note_list,
    SmartLibraryPage(store: store, player: player),
  ),
  (
    '备份增强',
    '校验、恢复预览与合并导入',
    CupertinoIcons.shield_fill,
    BackupPage(store: store, player: player),
  ),
];

/// Responsive entry grid shared by the Soda home tab and the hub.
class SodaEntryGrid extends StatelessWidget {
  const SodaEntryGrid({super.key, required this.entries});
  final List<SodaEntry> entries;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900
            ? 3
            : constraints.maxWidth >= 560
                ? 2
                : 1;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: SodaLayout.md,
            crossAxisSpacing: SodaLayout.md,
            mainAxisExtent: 134,
          ),
          itemCount: entries.length,
          itemBuilder: (context, i) {
            final entry = entries[i];
            return QuickAction(
              title: entry.$1,
              detail: entry.$2,
              icon: entry.$3,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => entry.$4),
              ),
            );
          },
        );
      },
    );
  }
}

/// Soda 5.0 home tab: its own page in the shell, reusing the
/// entry section for the four main entries and the shared entry
/// grid for the rest, so nothing is stacked twice.
class SodaHomePage extends StatelessWidget {
  const SodaHomePage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(top: SodaLayout.sm),
      children: [
        const PageHeader(
          eyebrow: 'Soda · Home',
          title: 'Soda',
          subtitle: 'Soda Now、智能发现、电台、心情和你的听歌洞察都在这里。',
        ),
        const SizedBox(height: SodaLayout.lg),
        Soda30EntrySection(store: store, player: player, title: '开始听'),
        const SizedBox(height: SodaLayout.xxl),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: SodaLayout.inset),
          child: SectionHeader(
            title: '发现与洞察',
            subtitle: '按你的真实听歌记录整理，不编数据',
          ),
        ),
        const SizedBox(height: SodaLayout.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
          // The first four entries already sit in the entry
          // section above; the grid carries the remaining pages.
          child: SodaEntryGrid(
              entries: sodaEntries(store, player).skip(4).toList()),
        ),
        const SizedBox(height: SodaLayout.xxl),
      ],
    );
  }
}

class Soda30HubPage extends StatelessWidget {
  const Soda30HubPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: 'Soda',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          const SectionHeader(
            title: '发现与洞察',
            subtitle: '按你的真实听歌记录整理，不编数据',
          ),
          const SizedBox(height: SodaLayout.lg),
          SodaEntryGrid(entries: sodaEntries(store, player)),
        ],
      ),
    );
  }
}

/// Entry section used on the Soda home tab and the library page.
class Soda30EntrySection extends StatelessWidget {
  const Soda30EntrySection(
      {super.key,
      required this.store,
      required this.player,
      this.title = 'Soda'});
  final Store store;
  final PlayerCtl player;
  final String title;

  @override
  Widget build(BuildContext context) {
    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: title,
            subtitle: 'Soda Now、智能发现、电台与心情',
            trailing: SodaChip(
              title: '全部',
              icon: CupertinoIcons.chevron_right,
              selected: true,
              onTap: () => open(Soda30HubPage(store: store, player: player)),
            ),
          ),
          const SizedBox(height: SodaLayout.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: QuickAction(
                  title: 'Soda Now',
                  detail: '正在播放与今日听歌',
                  icon: CupertinoIcons.play_circle_fill,
                  emphasized: true,
                  onTap: () => open(SodaNowPage(store: store, player: player)),
                ),
              ),
              const SizedBox(width: SodaLayout.md),
              Expanded(
                child: QuickAction(
                  title: '智能发现',
                  detail: '每日推荐与冷门好歌',
                  icon: CupertinoIcons.sparkles,
                  onTap: () =>
                      open(DiscoveryPage(store: store, player: player)),
                ),
              ),
            ],
          ),
          const SizedBox(height: SodaLayout.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: QuickAction(
                  title: '电台',
                  detail: '连续听，不用选歌',
                  icon: CupertinoIcons.dot_radiowaves_left_right,
                  onTap: () => open(RadioPage(store: store, player: player)),
                ),
              ),
              const SizedBox(width: SodaLayout.md),
              Expanded(
                child: QuickAction(
                  title: '心情',
                  detail: '八种心情一键开听',
                  icon: CupertinoIcons.heart_circle_fill,
                  onTap: () => open(MoodPage(store: store, player: player)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------- discovery page -------------------------------

enum _DiscoveryTab { daily, newSongs, similar, extend, artists, cold }

extension on _DiscoveryTab {
  String get label => switch (this) {
        _DiscoveryTab.daily => '每日推荐',
        _DiscoveryTab.newSongs => '新歌',
        _DiscoveryTab.similar => '相似歌曲',
        _DiscoveryTab.extend => '当前延伸',
        _DiscoveryTab.artists => '歌手探索',
        _DiscoveryTab.cold => '冷门好歌',
      };
}

class DiscoveryPage extends StatefulWidget {
  const DiscoveryPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<DiscoveryPage> createState() => _DiscoveryPageState();
}

class _DiscoveryPageState extends State<DiscoveryPage> {
  _DiscoveryTab tab = _DiscoveryTab.daily;
  bool loading = false;
  String? error;
  List<DiscoveryPick> picks = [];
  final data = Soda30Data.instance;

  /// Session cache per tab (10 minutes): switching back does
  /// not refetch; 换一批 always bypasses it. Daily picks are
  /// additionally persisted for the whole day.
  final Map<_DiscoveryTab, (DateTime, List<DiscoveryPick>)> _cache = {};

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    data.load().then((_) => _load());
  }

  Song? get _seed {
    if (player.current != null) return player.current;
    if (store.recent.isNotEmpty) return store.recent.first;
    if (store.liked.isNotEmpty) return store.liked.first;
    return null;
  }

  Future<List<Song>> _candidates() async {
    final topArtists = soda30Ranked(soda30ArtistPlays(store), take: 3)
        .map((e) => e.key)
        .toList();
    final parts = await Future.wait([
      ApiExtra.roam().catchError((_) => <Song>[]),
      soda30SearchMerged(topArtists),
    ]);
    return soda30Dedupe([...parts[0], ...parts[1]]);
  }

  Future<void> _load({bool refresh = false}) async {
    if (!refresh && tab != _DiscoveryTab.daily) {
      final hit = _cache[tab];
      if (hit != null &&
          DateTime.now().difference(hit.$1) < const Duration(minutes: 10)) {
        setState(() {
          picks = hit.$2;
          error = picks.isEmpty ? '暂时没有找到合适的歌，换一批或稍后再试。' : null;
          loading = false;
        });
        return;
      }
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final today = soda30DateKey(DateTime.now());
      switch (tab) {
        case _DiscoveryTab.daily:
          if (!refresh &&
              data.dailyDate == today &&
              data.dailySongs.isNotEmpty) {
            final songs =
                data.dailySongs.where((s) => !data.isDisliked(s)).toList();
            picks = [for (final s in songs) DiscoveryPick(s, '今日为你挑的')];
          } else {
            final candidates = await _candidates();
            final ranked = DiscoveryEngine.rank(
                candidates: candidates, store: store, data: data, take: 60);
            final ordered =
                soda30DailyOrder(ranked.map((p) => p.song).toList(), today);
            final reasonById = {for (final p in ranked) p.song.id: p.reason};
            final daily = ordered.take(20).toList();
            data.dailyDate = today;
            data.dailySongs = daily;
            data.save();
            picks = [
              for (final s in daily)
                DiscoveryPick(s, reasonById[s.id] ?? '今日为你挑的')
            ];
          }
        case _DiscoveryTab.similar:
          final seed = _seed;
          if (seed == null) {
            picks = const [];
            error = '先播放一首歌，这里会找和它相近的歌。';
          } else {
            final candidates = await soda30SearchMerged([
              seed.artist,
              seed.name,
              if (seed.album.isNotEmpty) seed.album
            ]);
            picks = DiscoveryEngine.similar(
                seed: seed, candidates: candidates, data: data, store: store);
          }
        case _DiscoveryTab.newSongs:
          final candidates =
              await soda30SearchMerged(['新歌', '最新单曲', '新专辑主打']);
          picks = [
            for (final pick in recommendSongs(
              candidates: candidates,
              store: store,
              data: data,
              take: 30,
              coldOnly: true,
            ))
              DiscoveryPick(pick.song, '新歌速递 · ${pick.reason}'),
          ];
        case _DiscoveryTab.extend:
          final seed = player.current;
          if (seed == null) {
            picks = const [];
            error = '先播放一首歌，这里会顺着当前队列往下延伸。';
          } else {
            final queueArtists = <String>{
              for (final song in player.queue)
                ...Api.splitArtists(song.artist).map((a) => a.trim()),
            }.where((a) => a.isNotEmpty).take(4).toList();
            final queueIds = player.queue.map((s) => s.id).toSet();
            final candidates = await soda30SearchMerged(queueArtists);
            picks = DiscoveryEngine.similar(
              seed: seed,
              candidates:
                  candidates.where((s) => !queueIds.contains(s.id)).toList(),
              data: data,
              store: store,
            );
          }
        case _DiscoveryTab.artists:
          final known = soda30ArtistPlays(store).keys.toSet();
          final roam = await ApiExtra.roam().catchError((_) => <Song>[]);
          final freshArtists = <String>[];
          for (final song in roam) {
            for (final artist in Api.splitArtists(song.artist)) {
              final name = artist.trim();
              if (name.isNotEmpty &&
                  !known.contains(name) &&
                  !data.dislikedArtists.contains(name) &&
                  !freshArtists.contains(name)) {
                freshArtists.add(name);
              }
            }
          }
          final candidates =
              await soda30SearchMerged(freshArtists.take(4).toList());
          // Same shared scorer as every other discovery tab:
          // negative feedback filtered, one artist capped.
          picks = [
            for (final pick in recommendSongs(
              candidates: candidates
                  .where((s) => !data.isDisliked(s))
                  .toList(),
              store: store,
              data: data,
              take: 30,
            ))
              DiscoveryPick(
                  pick.song, '你还没听过的歌手：${pick.song.artist}'),
          ];
        case _DiscoveryTab.cold:
          final candidates = await _candidates();
          picks = DiscoveryEngine.rank(
              candidates: candidates, store: store, data: data, coldOnly: true);
      }
      if (picks.isNotEmpty) _cache[tab] = (DateTime.now(), picks);
      if (picks.isEmpty && error == null) {
        error = '暂时没有找到合适的歌，换一批或稍后再试。';
      }
    } catch (_) {
      error = '加载失败，请检查网络后重试。';
    }
    if (mounted) setState(() => loading = false);
  }

  void _dislike(Song song) {
    data.recordEvent(SodaEventType.recommendationRejected, song,
        source: 'discovery');
    data.dislike(song);
    setState(() => picks.removeWhere((p) => p.song.id == song.id));
    toast(context, '已减少这类推荐，可在智能发现底部恢复');
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '智能发现',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final songs = picks.map((p) => p.song).toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in _DiscoveryTab.values)
                      SodaChip(
                        title: t.label,
                        selected: tab == t,
                        onTap: () {
                          setState(() => tab = t);
                          _load();
                        },
                      ),
                    SodaChip(
                      title: '换一批',
                      icon: CupertinoIcons.arrow_2_circlepath,
                      selected: true,
                      onTap: loading ? () {} : () => _load(refresh: true),
                    ),
                  ],
                ),
              ),
              if (tab == _DiscoveryTab.similar && _seed != null)
                soda30Note(context, '以《${_seed!.name}》— ${_seed!.artist} 为参照。'),
              soda30Note(context, '推荐按你的播放次数、喜欢和不喜欢记录排序；点拇指会记住并减少这类推荐。'),
              const SizedBox(height: SodaLayout.lg),
              if (loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (songs.isEmpty)
                Column(
                  children: [
                    SodaEmptyState(
                      title: '暂时没有推荐',
                      icon: CupertinoIcons.sparkles,
                      message: error ?? '换一批再试一次。',
                    ),
                    SodaChip(
                      title: '重试',
                      icon: CupertinoIcons.arrow_clockwise,
                      selected: true,
                      onTap: () => _load(refresh: true),
                    ),
                  ],
                )
              else ...[
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                  child: PlayShuffleActions(
                      songs: songs, player: player, source: 'discovery'),
                ),
                if (tab == _DiscoveryTab.extend) ...[
                  const SizedBox(height: SodaLayout.md),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: SodaLayout.inset),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      SodaChip(
                        title: '全部加入队列',
                        icon: CupertinoIcons.list_bullet,
                        selected: true,
                        onTap: () {
                          player.appendQueue(songs, source: 'discovery');
                          toast(context, '已加入队列，顺着当前队列往下听');
                        },
                      ),
                      SodaChip(
                        title: '下一首就听这些',
                        icon: CupertinoIcons.forward_fill,
                        onTap: () {
                          player.playNext(songs, source: 'discovery');
                          toast(context, '已排到下一首');
                        },
                      ),
                    ]),
                  ),
                ],
                const SizedBox(height: SodaLayout.md),
                soda30SongRows(
                  context,
                  songs: songs,
                  store: store,
                  player: player,
                  reasons: picks.map((p) => p.reason).toList(),
                  onDislike: _dislike,
                  source: 'discovery',
                  onTapSong: (song) => data.recordEvent(
                      SodaEventType.recommendationAccepted, song,
                      source: 'discovery'),
                ),
              ],
              if (data.dislikedIds.isNotEmpty ||
                  data.dislikedArtists.isNotEmpty) ...[
                const SizedBox(height: SodaLayout.lg),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                  child: OutlinedButton(
                    onPressed: () {
                      data.clearDislikes();
                      toast(context, '已恢复全部不喜欢记录');
                      _load(refresh: true);
                    },
                    child: Text(
                        '恢复不喜欢记录（${data.dislikedIds.length} 首歌、${data.dislikedArtists.length} 位歌手）'),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

// ------------------------------ radio page ---------------------------------

class RadioPage extends StatefulWidget {
  const RadioPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<RadioPage> createState() => _RadioPageState();
}

class _RadioPageState extends State<RadioPage> {
  final session = RadioSession();
  final data = Soda30Data.instance;
  RadioKind kind = RadioKind.mine;
  String style = soda30Styles.first;
  MoodDef mood = soda30Moods.first;
  bool loading = false;
  String? error;
  bool _refilling = false;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    data.load();
    player.addListener(_onPlayer);
  }

  @override
  void dispose() {
    player.removeListener(_onPlayer);
    super.dispose();
  }

  void _onPlayer() {
    final current = player.current;
    if (current != null && session.active) session.markPlayed(current);
    if (session.needsRefill(player.index) && !_refilling) {
      _refilling = true;
      _fetchCandidates().then((candidates) {
        _refilling = false;
        if (!mounted || !session.active) return;
        final ranked = recommendSongs(
          candidates: candidates.where((s) => !data.isDisliked(s)).toList(),
          store: store,
          data: data,
          take: candidates.length,
          maxPerArtist: kind == RadioKind.artist || kind == RadioKind.album
              ? candidates.length
              : 4,
          mood: kind == RadioKind.mood ? mood : null,
        ).map((pick) => pick.song).toList();
        final added = session.refill(ranked);
        if (added > 0) {
          // Extend the live queue without restarting playback.
          player.setQueue(session.window, source: 'radio-refill');
          setState(() {});
        }
      });
    }
  }

  Song? get _seed =>
      player.current ??
      (store.recent.isNotEmpty
          ? store.recent.first
          : store.liked.isNotEmpty
              ? store.liked.first
              : null);

  Future<List<Song>> _fetchCandidates() async {
    switch (kind) {
      case RadioKind.mine:
        final local = soda30LibrarySongs(store)
            .where((s) => !data.isDisliked(s))
            .toList()
          ..shuffle();
        final fresh = await _candidatesFromTaste();
        return soda30Dedupe([...local.take(10), ...fresh]);
      case RadioKind.similar:
        final seed = _seed;
        if (seed == null) return const [];
        final found = await soda30SearchMerged([seed.artist, seed.name]);
        return DiscoveryEngine.similar(
                seed: seed,
                candidates: found,
                data: data,
                store: store,
                take: 40)
            .map((p) => p.song)
            .toList();
      case RadioKind.artist:
        final seed = _seed;
        final artist = seed == null
            ? (soda30Ranked(soda30ArtistPlays(store), take: 1).firstOrNull?.key)
            : Api.splitArtists(seed.artist).firstOrNull;
        if (artist == null || artist.isEmpty) return const [];
        return soda30SearchMerged([artist]);
      case RadioKind.album:
        final seed = _seed;
        if (seed == null || seed.album.isEmpty) return const [];
        final found = await soda30SearchMerged([seed.album]);
        return found.where((s) => s.album == seed.album).toList();
      case RadioKind.style:
        return soda30SearchMerged(['$style 音乐', style]);
      case RadioKind.mood:
        final found = await soda30SearchMerged([mood.keyword]);
        final local = soda30LibrarySongs(store)
            .where((s) => mood.fitsLocal(s) && !data.isDisliked(s))
            .toList()
          ..shuffle();
        return soda30Dedupe([...found, ...local.take(8)]);
    }
  }

  Future<List<Song>> _candidatesFromTaste() async {
    final topArtists = soda30Ranked(soda30ArtistPlays(store), take: 3)
        .map((e) => e.key)
        .toList();
    final parts = await Future.wait([
      ApiExtra.roam().catchError((_) => <Song>[]),
      soda30SearchMerged(topArtists),
    ]);
    final ranked = DiscoveryEngine.rank(
        candidates: soda30Dedupe([...parts[0], ...parts[1]]),
        store: store,
        data: data,
        take: 40);
    return ranked.map((p) => p.song).toList();
  }

  /// What this station is built from, shown before starting so
  /// the context is never a mystery.
  String get _contextText {
    final seed = _seed;
    return switch (kind) {
      RadioKind.mine => '按你的喜欢、常听歌手和新歌混合组台',
      RadioKind.similar =>
        seed == null ? '先播放一首歌，电台才有参照' : '以《${seed.name}》— ${seed.artist} 为参照',
      RadioKind.artist => seed == null
          ? '按你最常听的歌手组台'
          : '只听 ${Api.splitArtists(seed.artist).firstOrNull ?? seed.artist} 的歌',
      RadioKind.album => seed == null || seed.album.isEmpty
          ? '当前歌曲没有专辑信息'
          : '只听专辑《${seed.album}》里的歌',
      RadioKind.style => '按「$style」风格搜索组台',
      RadioKind.mood => '按「${mood.name}」心情组台：${mood.detail}',
    };
  }

  void _rememberStation() {
    final seed = _seed;
    data.addRadioHistory(RadioHistoryEntry(
      kind: kind.name,
      label: kind.label,
      seed: switch (kind) {
        RadioKind.style => style,
        RadioKind.mood => mood.name,
        RadioKind.artist =>
          seed == null ? '' : (Api.splitArtists(seed.artist).firstOrNull ?? ''),
        RadioKind.album => seed?.album ?? '',
        _ => seed?.name ?? '',
      },
      atMs: DateTime.now().millisecondsSinceEpoch,
      style: kind == RadioKind.style ? style : '',
      mood: kind == RadioKind.mood ? mood.name : '',
    ));
  }

  Future<void> _start({bool regenerate = false}) async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final fetched =
          (await _fetchCandidates()).where((s) => !data.isDisliked(s)).toList();
      // One shared scorer orders the radio too; a single
      // artist or album station is exempt from the cap.
      final candidates = recommendSongs(
        candidates: fetched,
        store: store,
        data: data,
        take: fetched.length,
        maxPerArtist: kind == RadioKind.artist || kind == RadioKind.album
            ? fetched.length
            : 4,
        mood: kind == RadioKind.mood ? mood : null,
      ).map((pick) => pick.song).toList();
      if (candidates.isEmpty) {
        error = switch (kind) {
          RadioKind.album => '当前歌曲没有专辑信息，换一首再开专辑电台。',
          RadioKind.similar || RadioKind.artist => '先播放一首歌，电台才有参照。',
          _ => '暂时没有找到可播的歌，稍后再试。',
        };
      } else if (regenerate && session.active) {
        session.regenerate(candidates, keepCurrent: player.current);
        if (player.current == null) {
          // Nothing sounding to keep: start the fresh window
          // instead of pointing the index at a silent song.
          await player.playQueue(session.window, 0, source: 'radio');
        } else {
          player.setQueue(session.window,
              source: 'radio-regenerate', index: 0);
        }
      } else {
        session.start(candidates,
            currentQueue: player.queue, currentIndex: player.index);
        await player.playQueue(session.window, 0, source: 'radio');
        _rememberStation();
      }
    } catch (_) {
      error = '电台加载失败，请检查网络后重试。';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _exitRadio() async {
    final restore = session.exitRestore();
    setState(() {});
    if (restore == null) {
      toast(context, '已退出电台');
      return;
    }
    await player.playQueue(restore.$1, restore.$2, source: 'radio-exit');
    if (mounted) toast(context, '已恢复之前的队列');
  }

  void _dislikeCurrent() {
    final current = player.current;
    if (current == null) return;
    data.recordEvent(SodaEventType.recommendationRejected, current,
        source: 'radio');
    data.dislike(current);
    session.remove(current);
    player.setQueue(session.window, source: 'radio-dislike');
    toast(context, '已跳过并减少这类推荐');
    player.next();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '电台',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final current = player.current;
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () =>
                  player.toggle(),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  player.next(),
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                  player.previous(),
            },
            child: Focus(
              autofocus: true,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final k in RadioKind.values)
                          SodaChip(
                            title: k.label,
                            selected: kind == k,
                            onTap: () => setState(() => kind = k),
                          ),
                      ],
                    ),
                  ),
                  if (kind == RadioKind.style)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final s in soda30Styles)
                            SodaChip(
                              title: s,
                              selected: style == s,
                              onTap: () => setState(() => style = s),
                            ),
                        ],
                      ),
                    ),
                  if (kind == RadioKind.mood)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in soda30Moods)
                            SodaChip(
                              title: m.name,
                              icon: m.icon,
                              selected: mood == m,
                              onTap: () {
                                setState(() => mood = m);
                                data.recordEvent(
                                    SodaEventType.moodSelected, null,
                                    source: m.name);
                              },
                            ),
                        ],
                      ),
                    ),
                  soda30Note(context, _contextText),
                  soda30Note(context,
                      '电台保持有限窗口，听下去会自动补充新歌；退出电台会恢复之前的队列。键盘：空格暂停，左右方向键切歌。'),
                  if (data.radioHistory.isNotEmpty) ...[
                    const SizedBox(height: SodaLayout.lg),
                    const Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                      child: SectionHeader(
                          title: '历史电台', subtitle: '点一个，按原来的方式重新开台'),
                    ),
                    const SizedBox(height: SodaLayout.sm),
                    for (final entry in data.radioHistory.take(6))
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: SodaLayout.inset),
                        leading: const Icon(
                            CupertinoIcons.dot_radiowaves_left_right,
                            size: 20),
                        title: Text(entry.seed.isEmpty
                            ? entry.label
                            : '${entry.label} · ${entry.seed}'),
                        subtitle: Text(
                            '${DateTime.fromMillisecondsSinceEpoch(entry.atMs).month}月${DateTime.fromMillisecondsSinceEpoch(entry.atMs).day}日开过'),
                        trailing:
                            const Icon(CupertinoIcons.play_fill, size: 16),
                        onTap: loading
                            ? null
                            : () {
                                setState(() {
                                  kind = RadioKind.values.firstWhere(
                                      (k) => k.name == entry.kind,
                                      orElse: () => RadioKind.mine);
                                  if (entry.style.isNotEmpty) {
                                    style = entry.style;
                                  }
                                  if (entry.mood.isNotEmpty) {
                                    mood = soda30Moods.firstWhere(
                                        (m) => m.name == entry.mood,
                                        orElse: () => mood);
                                  }
                                });
                                _start(regenerate: session.active);
                              },
                      ),
                  ],
                  const SizedBox(height: SodaLayout.lg),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: SodaLayout.inset),
                    child: _extraPrimaryButton(
                      context,
                      label: loading
                          ? '正在准备电台…'
                          : session.active
                              ? '重新生成${kind.label}'
                              : '开启${kind.label}',
                      icon: CupertinoIcons.dot_radiowaves_left_right,
                      onPressed: loading
                          ? null
                          : () => _start(regenerate: session.active),
                    ),
                  ),
                  if (error != null) soda30Note(context, error!),
                  if (session.active && current != null) ...[
                    const SizedBox(height: SodaLayout.xl),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: SodaLayout.inset),
                      child: SectionHeader(
                        title: '正在播放',
                        subtitle:
                            '窗口内 ${session.window.length} 首 · 已听 ${session.playedIds.length} 首',
                      ),
                    ),
                    const SizedBox(height: SodaLayout.md),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: SodaLayout.inset),
                      child: Row(
                        children: [
                          Cover(url: current.cover, size: 64),
                          const SizedBox(width: SodaLayout.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(current.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600)),
                                Text(current.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: SodaLayout.md),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: SodaLayout.inset),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          SodaChip(
                            title: player.playing ? '暂停' : '播放',
                            icon: player.playing
                                ? CupertinoIcons.pause_fill
                                : CupertinoIcons.play_fill,
                            selected: true,
                            onTap: () => player.toggle(),
                          ),
                          SodaChip(
                            title: '跳过',
                            icon: CupertinoIcons.forward_fill,
                            onTap: () => player.next(),
                          ),
                          SodaChip(
                            title: store.isLiked(current) ? '已喜欢' : '喜欢',
                            icon: CupertinoIcons.heart_fill,
                            selected: store.isLiked(current),
                            onTap: () => store.toggleLiked(current),
                          ),
                          SodaChip(
                            title: '不喜欢',
                            icon: CupertinoIcons.hand_thumbsdown,
                            onTap: _dislikeCurrent,
                          ),
                          SodaChip(
                            title: '退出电台',
                            icon: CupertinoIcons.xmark_circle,
                            onTap: _exitRadio,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: SodaLayout.lg),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: SodaLayout.inset),
                      child: const SectionHeader(title: '接下来'),
                    ),
                    const SizedBox(height: SodaLayout.sm),
                    soda30SongRows(
                      context,
                      songs: session.window,
                      store: store,
                      player: player,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// ------------------------------ mood page ----------------------------------

/// Mood list: eight moods, the ones pinned as favourites, and
/// the real selection history from the event log. Tapping a
/// mood opens its detail page.
class MoodPage extends StatefulWidget {
  const MoodPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<MoodPage> createState() => _MoodPageState();
}

class _MoodPageState extends State<MoodPage> {
  final data = Soda30Data.instance;
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    data.load();
  }

  void _open(MoodDef mood) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              MoodDetailPage(store: store, player: player, mood: mood),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '心情',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 900
                ? 4
                : constraints.maxWidth >= 560
                    ? 3
                    : 2;
            final favourites = [
              for (final mood in soda30Moods)
                if (data.favoriteMoods.contains(mood.name)) mood,
            ];
            final history = <String>[];
            for (final event in data.events.reversed) {
              if (event.type != SodaEventType.moodSelected) continue;
              final name = event.source ?? '';
              if (name.isNotEmpty && !history.contains(name)) {
                history.add(name);
              }
              if (history.length >= 6) break;
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                const SectionHeader(
                    title: '现在想听什么感觉？', subtitle: '点一张卡，马上组一队歌'),
                const SizedBox(height: SodaLayout.lg),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: SodaLayout.md,
                    crossAxisSpacing: SodaLayout.md,
                    mainAxisExtent: 134,
                  ),
                  itemCount: soda30Moods.length,
                  itemBuilder: (context, i) {
                    final mood = soda30Moods[i];
                    return QuickAction(
                      title: data.favoriteMoods.contains(mood.name)
                          ? '${mood.name} ♥'
                          : mood.name,
                      detail: mood.detail,
                      icon: mood.icon,
                      emphasized: data.favoriteMoods.contains(mood.name),
                      onTap: () => _open(mood),
                    );
                  },
                ),
                if (favourites.isNotEmpty) ...[
                  const SizedBox(height: SodaLayout.xl),
                  const SectionHeader(title: '收藏的心情', subtitle: '在心情详情里点收藏'),
                  const SizedBox(height: SodaLayout.md),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final mood in favourites)
                      SodaChip(
                        title: mood.name,
                        icon: mood.icon,
                        selected: true,
                        onTap: () => _open(mood),
                      ),
                  ]),
                ],
                if (history.isNotEmpty) ...[
                  const SizedBox(height: SodaLayout.xl),
                  const SectionHeader(title: '最近选过', subtitle: '按选择记录'),
                  const SizedBox(height: SodaLayout.md),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final name in history)
                      SodaChip(
                        title: name,
                        onTap: () {
                          final mood = soda30Moods.firstWhere(
                              (m) => m.name == name,
                              orElse: () => soda30Moods.first);
                          _open(mood);
                        },
                      ),
                  ]),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One mood in full: its queue with play / shuffle, queue
/// switching （下一首 / 加入队列 without replacing playback),
/// favourite pinning, and per-song dislike feedback that the
/// shared profile learns from.
class MoodDetailPage extends StatefulWidget {
  const MoodDetailPage(
      {super.key,
      required this.store,
      required this.player,
      required this.mood});
  final Store store;
  final PlayerCtl player;
  final MoodDef mood;
  @override
  State<MoodDetailPage> createState() => _MoodDetailPageState();
}

class _MoodDetailPageState extends State<MoodDetailPage> {
  bool loading = true;
  List<Song> songs = [];
  List<String> reasons = [];
  String? error;
  final data = Soda30Data.instance;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;
  MoodDef get mood => widget.mood;

  @override
  void initState() {
    super.initState();
    data.load().then((_) => _load());
  }

  Future<void> _load() async {
    data.recordEvent(SodaEventType.moodSelected, null, source: mood.name);
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final found = await soda30SearchMerged([mood.keyword]);
      final local = soda30LibrarySongs(store)
          .where((s) => mood.fitsLocal(s) && !data.isDisliked(s))
          .toList()
        ..shuffle();
      final merged = soda30Dedupe([
        ...found.where((s) => !data.isDisliked(s)),
        ...local.take(8),
      ]);
      final picks = recommendSongs(
        candidates: merged,
        store: store,
        data: data,
        take: 30,
        maxPerArtist: 4,
        mood: mood,
      );
      songs = [for (final pick in picks) pick.song];
      reasons = [for (final pick in picks) pick.reason];
      if (songs.isEmpty) error = '暂时没有找到合适的歌，稍后再试。';
    } catch (_) {
      error = '加载失败，请检查网络后重试。';
    }
    if (mounted) setState(() => loading = false);
  }

  void _dislike(Song song) {
    data.recordEvent(SodaEventType.recommendationRejected, song,
        source: 'mood:${mood.name}');
    data.dislike(song);
    setState(() {
      final at = songs.indexWhere((s) => s.id == song.id);
      if (at >= 0) {
        songs.removeAt(at);
        if (at < reasons.length) reasons.removeAt(at);
      }
    });
    toast(context, '已减少这类推荐');
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '${mood.name}心情',
      child: AnimatedBuilder(
        animation: Listenable.merge([store, player, data]),
        builder: (context, _) {
          final favourite = data.favoriteMoods.contains(mood.name);
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                child: SectionHeader(
                  title: '${mood.name}歌单',
                  subtitle: '${mood.detail} · 按「${mood.keyword}」搜索，并混入你的收藏',
                ),
              ),
              const SizedBox(height: SodaLayout.md),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  SodaChip(
                    title: favourite ? '已收藏心情' : '收藏这个心情',
                    icon: favourite
                        ? CupertinoIcons.heart_fill
                        : CupertinoIcons.heart,
                    selected: favourite,
                    onTap: () {
                      final now = data.toggleFavoriteMood(mood.name);
                      toast(context,
                          now ? '已收藏「${mood.name}」心情' : '已取消收藏「${mood.name}」心情');
                    },
                  ),
                  SodaChip(
                    title: '换一批',
                    icon: CupertinoIcons.arrow_2_circlepath,
                    onTap: loading ? null : _load,
                  ),
                  if (songs.isNotEmpty) ...[
                    SodaChip(
                      title: '下一首就听这些',
                      icon: CupertinoIcons.forward_fill,
                      onTap: () {
                        player.playNext(songs, source: 'mood');
                        toast(context, '已排到下一首，不打断当前播放');
                      },
                    ),
                    SodaChip(
                      title: '加入队列',
                      icon: CupertinoIcons.list_bullet,
                      onTap: () {
                        player.appendQueue(songs, source: 'mood');
                        toast(context, '已加入队列末尾');
                      },
                    ),
                  ],
                ]),
              ),
              const SizedBox(height: SodaLayout.lg),
              if (loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (songs.isEmpty)
                Column(children: [
                  SodaEmptyState(
                    title: '暂时没有歌',
                    icon: mood.icon,
                    message: error ?? '换个心情试试。',
                  ),
                  SodaChip(
                    title: '重试',
                    icon: CupertinoIcons.arrow_clockwise,
                    selected: true,
                    onTap: _load,
                  ),
                ])
              else ...[
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                  child: PlayShuffleActions(
                      songs: songs, player: player, source: 'mood'),
                ),
                const SizedBox(height: SodaLayout.md),
                soda30SongRows(
                  context,
                  songs: songs,
                  store: store,
                  player: player,
                  reasons: reasons,
                  source: 'mood',
                  onDislike: _dislike,
                  onTapSong: (song) => data.recordEvent(
                      SodaEventType.recommendationAccepted, song,
                      source: 'mood:${mood.name}'),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
