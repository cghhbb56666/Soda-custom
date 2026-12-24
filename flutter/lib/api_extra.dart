part of 'main.dart';

// Extra catalog surfaces: grouped search, artist / album / playlist
// pages, roam feed, comments, playlist import, line-config refresh and
// release check. Visible copy names lines only (线路一 / 线路二 / 线路三).

class SongComment {
  SongComment({
    required this.user,
    required this.content,
    required this.timeText,
    this.likedCount = 0,
    this.avatar,
  });

  final String user;
  final String content;
  final String timeText;
  final int likedCount;
  final String? avatar;
}

class ArtistItem {
  ArtistItem({
    required this.id,
    required this.name,
    this.cover,
    required this.line,
  });

  final String id;
  final String name;
  final String? cover;
  final Line line;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'cover': cover,
        'line': line.name,
      };

  factory ArtistItem.fromJson(Map<String, dynamic> j) => ArtistItem(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        cover: j['cover'] as String?,
        line: Line.values
            .firstWhere((e) => e.name == j['line'], orElse: () => Line.one),
      );
}

class AlbumItem {
  AlbumItem({
    required this.id,
    required this.name,
    this.artist = '',
    this.cover,
    required this.line,
    this.type,
    this.year,
    this.trackCount,
    this.publishTime,
  });

  final String id;
  final String name;
  final String artist;
  final String? cover;
  final Line line;

  /// Release kind as the catalog reports it (专辑 / EP / Single …),
  /// null when the source row carries no type. Shelves only split
  /// EP·单曲 out when this is actually present.
  final String? type;

  /// Release year when the source row carries a publish time.
  final int? year;

  /// Track count when the source row carries one (size).
  final int? trackCount;

  /// Release time in milliseconds, when the source row
  /// carries one. The artist page features the newest
  /// album by this; undated albums never win.
  final int? publishTime;

  bool get isEpOrSingle {
    final t = (type ?? '').toLowerCase();
    if (t.contains('ep') || t.contains('single') || t.contains('单曲')) {
      return true;
    }
    if (t.contains('专辑') || t.contains('album')) return false;
    final count = trackCount;
    return count != null && count >= 1 && count <= 3;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'artist': artist,
        'cover': cover,
        'line': line.name,
        'type': type,
        'year': year,
        'trackCount': trackCount,
        'publishTime': publishTime,
      };

  factory AlbumItem.fromJson(Map<String, dynamic> j) => AlbumItem(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        artist: j['artist'] as String? ?? '',
        cover: j['cover'] as String?,
        line: Line.values
            .firstWhere((e) => e.name == j['line'], orElse: () => Line.one),
        type: j['type'] is String && (j['type'] as String).isNotEmpty
            ? j['type'] as String
            : null,
        year: (j['year'] as num?)?.toInt(),
        trackCount: (j['trackCount'] as num?)?.toInt(),
        publishTime: (j['publishTime'] as num?)?.toInt(),
      );
}

class PlaylistItem {
  PlaylistItem({
    required this.id,
    required this.name,
    this.cover,
    this.count = 0,
    required this.line,
  });

  final String id;
  final String name;
  final String? cover;
  final int count;
  final Line line;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'cover': cover,
        'count': count,
        'line': line.name,
      };

  factory PlaylistItem.fromJson(Map<String, dynamic> j) => PlaylistItem(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        cover: j['cover'] as String?,
        count: (j['count'] as num?)?.toInt() ?? 0,
        line: Line.values
            .firstWhere((e) => e.name == j['line'], orElse: () => Line.one),
      );
}

class SearchBundle {
  SearchBundle({
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.playlists = const [],
    this.allFailed = false,
  });
  final bool allFailed;

  final List<Song> songs;
  final List<ArtistItem> artists;
  final List<AlbumItem> albums;
  final List<PlaylistItem> playlists;
}

/// Roam outcome: the songs plus whether they were seeded by the
/// user's own listening (true) or are the chart fallback (false).
class RoamResult {
  const RoamResult({required this.songs, required this.seeded});
  final List<Song> songs;
  final bool seeded;
}

class ApiExtra {
  // --------------------------- grouped search ---------------------------

  /// Songs come from all three lines (same merge as [Api.search]);
  /// artists / albums / playlists come from line one grouped search.
  /// Any failing part degrades to an empty list, never throws.
  static Future<SearchBundle> searchAll(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return SearchBundle();
    var failures = 0;
    Future<T> guard<T>(Future<T> f, T empty) => f.catchError((_) {
          failures++;
          return empty;
        });
    final parts = await Future.wait<Object>([
      // Songs count as failed only when every line failed;
      // Api.search alone swallows per-line failures.
      Api.searchTracked(kw).then((r) {
        if (r.$2) failures++;
        return r.$1;
      }).catchError((_) {
        failures++;
        return <Song>[];
      }),
      guard(_wyArtists(kw), <ArtistItem>[]),
      guard(_wyAlbums(kw), <AlbumItem>[]),
      guard(_wyPlaylists(kw), <PlaylistItem>[]),
    ]);
    return SearchBundle(
      allFailed: failures == 4,
      songs: parts[0] as List<Song>,
      artists: parts[1] as List<ArtistItem>,
      albums: parts[2] as List<AlbumItem>,
      playlists: parts[3] as List<PlaylistItem>,
    );
  }

  static Future<Map<String, dynamic>> _cloudSearch(
    String kw,
    String type,
  ) async {
    final url = Uri.parse(
            Api.ep('wySearch', 'https://music.163.com/api/cloudsearch/pc'))
        .replace(
      queryParameters: {'s': kw, 'type': type, 'offset': '0', 'limit': '20'},
    );
    final json = Api._m(await Api._json(url, headers: Api._wyHeaders));
    return Api._m(json['result']);
  }

  static Future<List<ArtistItem>> _wyArtists(String kw) async {
    final result = await _cloudSearch(kw, '100');
    return Api._l(result['artists'])
        .map((raw) {
          final item = Api._m(raw);
          final pic = Api._s(item['picUrl']).isNotEmpty
              ? Api._s(item['picUrl'])
              : Api._s(item['img1v1Url']);
          return ArtistItem(
            id: Api._s(item['id']),
            name: Api._s(item['name']),
            cover: pic.isEmpty ? null : pic,
            line: Line.one,
          );
        })
        .where((a) => a.id.isNotEmpty && a.name.isNotEmpty)
        .toList();
  }

  static Future<List<AlbumItem>> _wyAlbums(String kw) async {
    final result = await _cloudSearch(kw, '10');
    return Api._l(result['albums'])
        .map((raw) {
          final item = Api._m(raw);
          final pic = Api._s(item['picUrl']).isNotEmpty
              ? Api._s(item['picUrl'])
              : Api._s(item['blurPicUrl']);
          var artist = Api._s(Api._m(item['artist'])['name']);
          if (artist.isEmpty) {
            artist = Api._l(item['artists'])
                .map((a) => Api._s(Api._m(a)['name']))
                .join(' / ');
          }
          final publishMs = Api._i(item['publishTime']);
          final type = Api._s(item['type']).trim();
          return AlbumItem(
            id: Api._s(item['id']),
            name: Api._s(item['name']),
            artist: artist,
            cover: pic.isEmpty ? null : pic,
            line: Line.one,
            type: type.isEmpty ? null : type,
            year: publishMs > 0
                ? DateTime.fromMillisecondsSinceEpoch(publishMs).year
                : null,
            publishTime: publishMs > 0 ? publishMs : null,
            trackCount: Api._i(item['size']) > 0
                ? Api._i(item['size'])
                : null,
          );
        })
        .where((a) => a.id.isNotEmpty && a.name.isNotEmpty)
        .toList();
  }

  static Future<List<PlaylistItem>> _wyPlaylists(String kw) async {
    final result = await _cloudSearch(kw, '1000');
    return Api._l(result['playlists'])
        .map((raw) {
          final item = Api._m(raw);
          final pic = Api._s(item['coverImgUrl']);
          return PlaylistItem(
            id: Api._s(item['id']),
            name: Api._s(item['name']),
            cover: pic.isEmpty ? null : pic,
            count: Api._i(item['trackCount']),
            line: Line.one,
          );
        })
        .where((p) => p.id.isNotEmpty && p.name.isNotEmpty)
        .toList();
  }

  // ------------------------- line-one song rows -------------------------

  /// Parses both row shapes line one returns (ar/al/dt and
  /// artists/album/duration).
  static Song _wySong(Map<String, dynamic> item) {
    final album = Api._m(item['al'] ?? item['album']);
    final pic = Api._s(album['picUrl']);
    return Song(
      name: Api._s(item['name']),
      artist: Api._l(item['ar'] ?? item['artists'])
          .map((a) => Api._s(Api._m(a)['name']))
          .join(' / '),
      album: Api._s(album['name']),
      cover: pic.isEmpty ? null : pic,
      durationMS: Api._i(item['dt'] ?? item['duration']),
      line: Line.one,
      handle: Api._s(item['id']),
    );
  }

  static List<Song> _wySongs(dynamic rows) => Api._l(rows)
      .map((raw) => _wySong(Api._m(raw)))
      .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
      .toList();

  // --------------------------- artist / album ---------------------------

  static Future<List<Song>> artistSongs(ArtistItem artist) async {
    try {
      switch (artist.line) {
        case Line.one:
          final url = Uri.parse(Api.ep(
                  'wyArtistSongs', 'https://music.163.com/api/v1/artist/songs'))
              .replace(
            queryParameters: {
              'id': artist.id,
              'order': 'hot',
              'offset': '0',
              'limit': '50',
            },
          );
          var songs = _wySongs(
            Api._m(await Api._json(url, headers: Api._wyHeaders))['songs'],
          );
          if (songs.isEmpty) {
            final detail = Api._m(
              await Api._json(
                Uri.parse(Api.ep(
                    'wyArtist', 'https://music.163.com/api/artist/{id}',
                    id: artist.id)),
                headers: Api._wyHeaders,
              ),
            );
            songs = _wySongs(detail['hotSongs']);
          }
          return songs;
        case Line.two:
          final found = await Api._qq(artist.name);
          return found
              .where((s) => _norm(s.artist).contains(_norm(artist.name)))
              .toList();
        case Line.three:
          final found = await Api._kugou(artist.name);
          return found
              .where((s) => _norm(s.artist).contains(_norm(artist.name)))
              .toList();
        case Line.local:
          return const [];
      }
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Song>> albumSongs(AlbumItem album) async {
    try {
      switch (album.line) {
        case Line.one:
          var json = Api._m(
            await Api._json(
              Uri.parse('https://music.163.com/api/v1/album/${album.id}'),
              headers: Api._wyHeaders,
            ),
          );
          var songs = _wySongs(json['songs']);
          if (songs.isEmpty) {
            json = Api._m(
              await Api._json(
                Uri.parse(Api.ep(
                    'wyAlbum', 'https://music.163.com/api/album/{id}',
                    id: album.id)),
                headers: Api._wyHeaders,
              ),
            );
            songs = _wySongs(Api._m(json['album'])['songs']);
          }
          return songs;
        case Line.two:
          final found = await Api._qq('${album.name} ${album.artist}');
          return found
              .where((s) => _norm(s.album) == _norm(album.name))
              .toList();
        case Line.three:
          final found = await Api._kugou('${album.name} ${album.artist}');
          return found
              .where((s) => _norm(s.album) == _norm(album.name))
              .toList();
        case Line.local:
          return const [];
      }
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Song>> playlistSongs(PlaylistItem item) async {
    try {
      switch (item.line) {
        case Line.one:
          return await _wyPlaylistSongs(item.id);
        case Line.two:
          return (await _qqPlaylist(item.id)).songs;
        case Line.three:
          return (await _kgPlaylist(item.id)).songs;
        case Line.local:
          return const [];
      }
    } catch (_) {
      return const [];
    }
  }

  /// Full line-one playlist: detail rows first, then any track ids the
  /// detail page truncated are filled in from the song-detail endpoint.
  static Future<List<Song>> _wyPlaylistSongs(String id) async {
    final url = Uri.parse(Api.ep(
            'wyPlaylist', 'https://music.163.com/api/v6/playlist/detail'))
        .replace(queryParameters: {'id': id});
    final json = Api._m(
      await Api._json(
        url,
        headers: Api._wyHeaders,
        timeout: const Duration(seconds: 8),
      ),
    );
    final playlist = Api._m(json['playlist']);
    var songs = _wySongs(playlist['tracks']);
    final trackIds = Api._l(playlist['trackIds'])
        .map((e) => Api._s(Api._m(e)['id']))
        .where((e) => e.isNotEmpty)
        .toList();
    if (trackIds.length > songs.length) {
      final byId = {for (final s in songs) s.handle: s};
      final missing = trackIds.where((t) => !byId.containsKey(t)).toList();
      for (var i = 0; i < missing.length; i += 200) {
        final batch = missing.sublist(i, min(i + 200, missing.length));
        try {
          final detailUrl = Uri.parse('https://music.163.com/api/song/detail/')
              .replace(queryParameters: {'ids': '[${batch.join(',')}]'});
          final detail = Api._m(
            await Api._json(
              detailUrl,
              headers: Api._wyHeaders,
              timeout: const Duration(seconds: 8),
            ),
          );
          for (final song in _wySongs(detail['songs'])) {
            byId[song.handle] = song;
          }
        } catch (_) {
          break;
        }
      }
      final ordered = <Song>[];
      for (final trackId in trackIds) {
        final song = byId[trackId];
        if (song != null) ordered.add(song);
      }
      if (ordered.length > songs.length) songs = ordered;
    }
    return songs;
  }

  /// Resolves a bare artist name (player title row) to a
  /// catalog artist: exact name first, then the first result.
  static Future<ArtistItem?> artistByName(String name) async {
    try {
      final found = await _wyArtists(name.trim());
      if (found.isEmpty) return null;
      return found.firstWhere(
        (a) => _norm(a.name) == _norm(name),
        orElse: () => found.first,
      );
    } catch (_) {
      return null;
    }
  }

  /// Resolves a bare album name to a catalog album, preferring
  /// the row that also credits this artist.
  static Future<AlbumItem?> albumByName(String name, String artist) async {
    try {
      final found = await _wyAlbums(name.trim());
      if (found.isEmpty) return null;
      return found.firstWhere(
        (a) =>
            _norm(a.name) == _norm(name) &&
            _norm(a.artist).contains(_norm(artist.split('/').first)),
        orElse: () => found.firstWhere(
          (a) => _norm(a.name) == _norm(name),
          orElse: () => found.first,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  // --------------------------- related shelves ---------------------------

  /// Albums under this artist's name, for the artist page shelf.
  /// Search-backed (the grouped album search), filtered to rows
  /// that actually credit the artist when such rows exist.
  static Future<List<AlbumItem>> artistAlbums(ArtistItem artist) async {
    try {
      final found = await _wyAlbums(artist.name);
      // Only albums that actually credit this artist; an empty
      // shelf falls back to albums grouped from the hot tracks.
      return found
          .where((a) => _norm(a.artist).contains(_norm(artist.name)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// More albums by the same artist (or same-titled albums when
  /// the artist is unknown), minus this album itself.
  static Future<List<AlbumItem>> relatedAlbums(AlbumItem album) async {
    try {
      final query = album.artist.trim().isNotEmpty
          ? album.artist.split('/').first.trim()
          : album.name;
      final found = await _wyAlbums(query);
      return found
          .where((a) => a.id != album.id && _norm(a.name) != _norm(album.name))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Playlists related to the one being viewed: searched by the
  /// artist who shows up most in it, and by its own name. The
  /// playlist itself is excluded; results are de-duplicated.
  static Future<List<PlaylistItem>> relatedPlaylists({
    required String name,
    String artist = '',
    String excludeId = '',
  }) async {
    final queries = <String>[
      if (artist.trim().isNotEmpty) artist.trim(),
      if (name.trim().isNotEmpty && name.trim() != artist.trim()) name.trim(),
    ];
    if (queries.isEmpty) return const [];
    final found = await Future.wait([
      for (final q in queries)
        _wyPlaylists(q).catchError((_) => <PlaylistItem>[]),
    ]);
    final seen = <String>{};
    final out = <PlaylistItem>[];
    for (final list in found) {
      for (final item in list) {
        if (item.id == excludeId || !seen.add(item.id)) continue;
        out.add(item);
        if (out.length >= 12) return out;
      }
    }
    return out;
  }

  // -------------------------------- roam --------------------------------

  /// Roam feed seeded by the user's own listening: songs by the
  /// artists in [seeds] (recent + liked), excluding the seed
  /// songs themselves. With no seeds — or when the seeded search
  /// comes back empty — it falls back to the chart feed and says
  /// so through [RoamResult.seeded], so the page copy stays true.
  static Future<RoamResult> roamSeeded(List<Song> seeds) async {
    final artists = <String>[];
    for (final song in seeds) {
      final artist = song.artist.split('/').first.trim();
      if (artist.isEmpty || artists.contains(artist)) continue;
      artists.add(artist);
      if (artists.length >= 3) break;
    }
    if (artists.isNotEmpty) {
      final seedIds = seeds.map((s) => s.id).toSet();
      final found = await Future.wait([
        for (final artist in artists)
          Api.search(artist).catchError((_) => <Song>[]),
      ]);
      final seen = <String>{};
      final songs = <Song>[];
      for (final list in found) {
        for (final song in list) {
          if (seedIds.contains(song.id) || !seen.add(song.id)) continue;
          songs.add(song);
        }
      }
      if (songs.isNotEmpty) {
        return RoamResult(
          songs: (songs..shuffle()).take(30).toList(),
          seeded: true,
        );
      }
    }
    final fallback = await roam();
    return RoamResult(songs: fallback, seeded: false);
  }

  /// Recommended / roam feed from line one's anonymous endpoints.
  /// Returns an empty list when every source fails.
  static Future<List<Song>> roam() async {
    try {
      final url = Uri.parse('https://music.163.com/api/personalized/newsong')
          .replace(queryParameters: {'limit': '30'});
      final json = Api._m(await Api._json(url, headers: Api._wyHeaders));
      final songs = Api._l(json['result'])
          .map((raw) => _wySong(Api._m(Api._m(raw)['song'])))
          .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
          .toList();
      if (songs.isNotEmpty) return songs..shuffle();
    } catch (_) {}
    try {
      final json = Api._m(
        await Api._json(
          Uri.parse('https://music.163.com/api/toplist/detail'),
          headers: Api._wyHeaders,
        ),
      );
      final charts = Api._l(json['list']);
      if (charts.isNotEmpty) {
        final pick = Api._m(charts[Random().nextInt(min(charts.length, 8))]);
        final songs = await _wyPlaylistSongs(Api._s(pick['id']));
        if (songs.isNotEmpty) {
          return (songs..shuffle()).take(30).toList();
        }
      }
    } catch (_) {}
    return const [];
  }

  // ------------------------------ comments ------------------------------

  /// Line-one comments. Songs from other lines are matched to the same
  /// song on line one first (tight name / artist / duration match).
  static Future<List<SongComment>> comments(Song song) async {
    try {
      final id =
          song.line == Line.one ? song.handle : await _matchLineOneId(song);
      if (id == null || id.isEmpty) return const [];
      var rows = await _commentRows(
        Api.ep('wyComments',
            'https://music.163.com/api/v1/resource/comments/R_SO_4_{id}',
            id: id),
      );
      if (rows.isEmpty) {
        rows = await _commentRows(
          'https://music.163.com/api/comment/music/$id',
        );
      }
      return rows;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<SongComment>> _commentRows(String base) async {
    try {
      final url = Uri.parse(base)
          .replace(queryParameters: {'limit': '50', 'offset': '0'});
      final json = Api._m(
        await Api._json(
          url,
          headers: Api._wyHeaders,
          timeout: const Duration(seconds: 8),
        ),
      );
      final seen = <String>{};
      final out = <SongComment>[];
      for (final raw in [
        ...Api._l(json['hotComments']),
        ...Api._l(json['comments']),
      ]) {
        final item = Api._m(raw);
        final user = Api._m(item['user']);
        final content = Api._s(item['content']).trim();
        if (content.isEmpty) continue;
        final key = '${Api._s(item['commentId'])}|$content';
        if (!seen.add(key)) continue;
        final avatar = Api._s(user['avatarUrl']);
        out.add(
          SongComment(
            user: Api._s(user['nickname']).isEmpty
                ? '听众'
                : Api._s(user['nickname']),
            content: content,
            timeText: _timeText(item),
            likedCount: Api._i(item['likedCount']),
            avatar: avatar.isEmpty ? null : avatar,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static String _timeText(Map<String, dynamic> item) {
    final given = Api._s(item['timeStr']);
    if (given.isNotEmpty) return given;
    final ms = Api._i(item['time']);
    if (ms <= 0) return '';
    final at = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 30) return '${diff.inDays}天前';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)}';
  }

  static Future<String?> _matchLineOneId(Song song) async {
    final found = await Api._netease('${song.name} ${song.artist}');
    Song? best;
    var bestScore = 0;
    for (final candidate in found) {
      var score = 0;
      if (_norm(candidate.name) == _norm(song.name)) {
        score += 4;
      } else if (_norm(candidate.name).contains(_norm(song.name)) ||
          _norm(song.name).contains(_norm(candidate.name))) {
        score += 2;
      } else {
        continue;
      }
      if (_artistOverlap(candidate.artist, song.artist)) score += 2;
      if (song.durationMS > 0 && candidate.durationMS > 0) {
        if ((candidate.durationMS - song.durationMS).abs() <= 5000) {
          score += 2;
        } else {
          score -= 3;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
    return bestScore >= 4 ? best?.handle : null;
  }

  // ------------------------------- import -------------------------------

  /// Imports a playlist from a line-one / line-two / line-three link, a
  /// short share link, or a plain-text list of song names (one per line,
  /// at most 50, each matched by search).
  static Future<Playlist> importAny(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) throw Exception('先粘贴歌单链接或歌名');

    final urlMatch = RegExp(r'https?://[^\s，。；;]+').firstMatch(trimmed);
    if (urlMatch != null) {
      final link = urlMatch.group(0)!;
      final direct = await _importLink(link);
      if (direct != null) return direct;
      final resolved = await _resolveShortLink(link);
      if (resolved != null && resolved != link) {
        final followed = await _importLink(resolved);
        if (followed != null) return followed;
      }
      throw Exception('没认出这个歌单链接，换个链接试试');
    }
    if (trimmed.contains('music.163.com') ||
        trimmed.contains('y.qq.com') ||
        trimmed.contains('kugou.com')) {
      final direct = await _importLink(trimmed);
      if (direct != null) return direct;
      throw Exception('没认出这个歌单链接，换个链接试试');
    }
    return _importTextList(trimmed);
  }

  static Future<Playlist?> _importLink(String link) async {
    if (link.contains('music.163.com')) {
      final id =
          RegExp(r'playlist[/\?&#]id=(\d+)').firstMatch(link)?.group(1) ??
              RegExp(r'playlist/(\d+)').firstMatch(link)?.group(1) ??
              RegExp(r'(?<![A-Za-z])id=(\d+)').firstMatch(link)?.group(1);
      if (id == null) return null;
      final songs = await _wyPlaylistSongs(id);
      if (songs.isEmpty) throw Exception('这个歌单暂时读不了，换个链接试试');
      return Playlist(
        id: '${DateTime.now().millisecondsSinceEpoch}',
        name: '导入歌单',
        songs: songs,
      );
    }
    if (link.contains('y.qq.com')) {
      final id = RegExp(r'(?:playlist|playsquare|songlist)/(\d+)')
              .firstMatch(link)
              ?.group(1) ??
          RegExp(r'(?:disstid|(?<![A-Za-z])id)=(\d+)')
              .firstMatch(link)
              ?.group(1);
      if (id == null) return null;
      return _qqPlaylist(id);
    }
    if (link.contains('kugou.com')) {
      final id = RegExp(r'(?:special/single|songlist|plist/list)/(\d+)')
              .firstMatch(link)
              ?.group(1) ??
          RegExp(r'(?:specialid|(?<![A-Za-z])id)=(\d+)')
              .firstMatch(link)
              ?.group(1);
      if (id == null) return null;
      return _kgPlaylist(id);
    }
    return null;
  }

  /// Follows a short share link to its final address, or null.
  static Future<String?> _resolveShortLink(String link) async {
    final client = Api._newClient();
    try {
      // The timeout covers reading the body too: a redirect
      // target that stalls mid-stream must not hang the import.
      final res = await () async {
        final response =
            await client.send(http.Request('GET', Uri.parse(link)));
        await response.stream.drain<void>();
        return response;
      }()
          .timeout(const Duration(seconds: 8));
      return res.request?.url.toString();
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static Future<Playlist> _qqPlaylist(String id) async {
    final url = Uri.parse(
      'https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg',
    ).replace(
      queryParameters: {
        'type': '1',
        'json': '1',
        'utf8': '1',
        'onlysong': '0',
        'new_format': '1',
        'disstid': id,
        'loginUin': '0',
        'hostUin': '0',
        'format': 'json',
        'inCharset': 'utf8',
        'outCharset': 'utf-8',
        'notice': '0',
        'platform': 'yqq.json',
        'needNewCode': '0',
      },
    );
    final json = Api._m(
      await Api._json(
        url,
        headers: Api._txHeaders,
        timeout: const Duration(seconds: 8),
      ),
    );
    final cdlist = Api._l(json['cdlist']);
    if (cdlist.isEmpty) throw Exception('这个歌单暂时读不了，换个链接试试');
    final cd = Api._m(cdlist.first);
    final songs = Api._l(cd['songlist'])
        .map((raw) {
          final item = Api._m(raw);
          final album = Api._m(item['album']);
          final albumMid = Api._s(album['mid']).isNotEmpty
              ? Api._s(album['mid'])
              : Api._s(item['albummid']);
          final name = Api._s(item['name']).isNotEmpty
              ? Api._s(item['name'])
              : Api._s(item['songname']);
          final handle = Api._s(item['mid']).isNotEmpty
              ? Api._s(item['mid'])
              : Api._s(item['songmid']);
          return Song(
            name: name,
            artist: Api._l(item['singer'])
                .map((a) => Api._s(Api._m(a)['name']))
                .join(' / '),
            album: Api._s(album['name']).isNotEmpty
                ? Api._s(album['name'])
                : Api._s(item['albumname']),
            cover: albumMid.isEmpty
                ? null
                : Api.ep('qqCover',
                    'https://y.gtimg.cn/music/photo_new/T002R500x500M000{mid}.jpg',
                    mid: albumMid),
            durationMS: Api._i(item['interval']) * 1000,
            line: Line.two,
            handle: handle,
            numericID: Api._s(item['id']).isNotEmpty
                ? Api._s(item['id'])
                : Api._s(item['songid']),
          );
        })
        .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
        .toList();
    if (songs.isEmpty) throw Exception('这个歌单暂时读不了，换个链接试试');
    final name = Api._s(cd['dissname']);
    return Playlist(
      id: '${DateTime.now().millisecondsSinceEpoch}',
      name: name.isEmpty ? '导入歌单' : name,
      songs: songs,
    );
  }

  static Future<Playlist> _kgPlaylist(String id) async {
    final songs = <Song>[];
    final seen = <String>{};
    var name = '';
    for (var page = 1; page <= 10; page++) {
      final url =
          Uri.parse('https://mobilecdn.kugou.com/api/v3/special/song').replace(
        queryParameters: {
          'specialid': id,
          'page': '$page',
          'pagesize': '100',
          'plat': '2',
          'version': '9108',
        },
      );
      final json = Api._m(
        await Api._json(url, timeout: const Duration(seconds: 8)),
      );
      final data = Api._m(json['data']);
      if (name.isEmpty) {
        name = Api._s(Api._m(data['special'])['specialname']).isNotEmpty
            ? Api._s(Api._m(data['special'])['specialname'])
            : Api._s(data['specialname']);
      }
      final rows = Api._l(data['info']);
      var added = 0;
      for (final raw in rows) {
        final item = Api._m(raw);
        final hash = Api._s(item['hash']).isNotEmpty
            ? Api._s(item['hash'])
            : Api._s(item['FileHash']);
        if (hash.isEmpty || !seen.add(hash)) continue;
        var title = Api._s(item['remark']).isNotEmpty
            ? Api._s(item['remark'])
            : Api._s(item['SongName']);
        var artist = Api._s(item['SingerName']);
        final filename = Api._s(item['filename']);
        if (filename.contains(' - ')) {
          final split = filename.indexOf(' - ');
          if (artist.isEmpty) artist = filename.substring(0, split).trim();
          if (title.isEmpty) title = filename.substring(split + 3).trim();
        }
        if (title.isEmpty) title = filename;
        final cover = Api._s(item['Image']).replaceAll('{size}', '400');
        songs.add(
          Song(
            name: title,
            artist: artist,
            album: Api._s(item['AlbumName']),
            cover: cover.isEmpty ? null : cover,
            durationMS: Api._i(item['duration'] ?? item['Duration']) * 1000,
            line: Line.three,
            handle: hash,
          ),
        );
        added++;
      }
      if (rows.length < 100 || added == 0) break;
    }
    if (songs.isEmpty) throw Exception('这个歌单暂时读不了，换个链接试试');
    return Playlist(
      id: '${DateTime.now().millisecondsSinceEpoch}',
      name: name.isEmpty ? '导入歌单' : name,
      songs: songs,
    );
  }

  static Future<Playlist> _importTextList(String text) async {
    final lines = <String>[];
    final seen = <String>{};
    for (final raw in text.split(RegExp(r'[\r\n]+'))) {
      final line = raw
          .trim()
          .replaceFirst(RegExp(r'^\d+\s*[.、)）:：-]\s*'), '')
          .replaceFirst(RegExp(r'^[-•·*]\s*'), '')
          .trim();
      if (line.isEmpty || !seen.add(line)) continue;
      lines.add(line);
      if (lines.length >= 50) break;
    }
    if (lines.isEmpty) throw Exception('先粘贴歌单链接或歌名');

    final picked = List<Song?>.filled(lines.length, null);
    for (var i = 0; i < lines.length; i += 5) {
      final end = min(i + 5, lines.length);
      final batch = await Future.wait(
        lines.sublist(i, end).map((line) async {
          try {
            final found = await Api.search(line);
            return _bestMatch(line, found);
          } catch (_) {
            return null;
          }
        }),
      );
      for (var j = 0; j < batch.length; j++) {
        picked[i + j] = batch[j];
      }
    }
    final songs = picked.whereType<Song>().toList();
    if (songs.isEmpty) throw Exception('这些歌名没搜到，检查一下再试');
    return Playlist(
      id: '${DateTime.now().millisecondsSinceEpoch}',
      name: '导入歌单',
      songs: songs,
    );
  }

  static Song? _bestMatch(String line, List<Song> found) {
    if (found.isEmpty) return null;
    var title = line;
    var artist = '';
    final dash = line.indexOf(' - ');
    if (dash > 0) {
      title = line.substring(0, dash).trim();
      artist = line.substring(dash + 3).trim();
    }
    Song? best;
    var bestScore = -1;
    for (final song in found) {
      var score = 0;
      if (_norm(song.name) == _norm(title)) {
        score += 4;
      } else if (_norm(song.name).contains(_norm(title)) ||
          _norm(title).contains(_norm(song.name))) {
        score += 2;
      }
      if (artist.isNotEmpty && _artistOverlap(song.artist, artist)) {
        score += 3;
      }
      if (_norm(line).contains(_norm(song.artist)) && song.artist.isNotEmpty) {
        score += 1;
      }
      if (score > bestScore) {
        bestScore = score;
        best = song;
      }
    }
    return bestScore >= 4 ? best : null;
  }

  // ------------------------- config / update ----------------------------

  static const _configMirrors = [
    'https://gh-proxy.com/https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json',
    'https://cdn.jsdelivr.net/gh/lauranthao/Soda@main/docs/line-config.json',
    'https://fastly.jsdelivr.net/gh/lauranthao/Soda@main/docs/line-config.json',
    'https://ghfast.top/https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json',
    'https://lauranthao.github.io/Soda/line-config.json',
    'https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json',
  ];
  static const _configKey = 'soda.lineConfig.v1';

  static Future<Map<String, dynamic>> _fetchLineConfig() async {
    // Mirrors race in parallel; the newest verified version
    // wins. Serial walking paid a full timeout per dead
    // mirror before reaching a live one.
    final results = await Future.wait([
      for (final url in _configMirrors)
        () async {
          try {
            final json = Api._m(await Api._json(Uri.parse(url),
                headers: const {'User-Agent': 'Soda'},
                timeout: const Duration(seconds: 8)));
            final config = Api._m(json['config']);
            if (config['version'] is num && config['endpoints'] is Map) {
              return config;
            }
          } catch (_) {}
          return null;
        }(),
    ]);
    Map<String, dynamic>? best;
    for (final config in results) {
      if (config == null) continue;
      if (best == null ||
          (config['version'] as num) > (best['version'] as num)) {
        best = config;
      }
    }
    if (best == null) throw Exception('config fetch failed');
    return best;
  }

  /// Loads the last applied config at startup.
  static Future<void> loadAppliedLineConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_configKey);
      if (raw == null) return;
      final config = Api._m(jsonDecode(raw));
      if (config['version'] is num) Api.lineConfig = config;
    } catch (_) {}
  }

  /// Fetches, validates, persists and applies the published line
  /// configuration. Returns its version label (for example `v11`).
  static Future<String> updateLineConfig() async {
    final config = await _fetchLineConfig();
    final version = (config['version'] as num).toInt();
    final current = Api.lineConfig['version'];
    if (current is num && version < current.toInt()) {
      throw Exception('线路配置版本异常');
    }
    // Only https endpoints on known music/config hosts are applied.
    final endpoints = Api._m(config['endpoints']);
    const allowed = [
      'music.163.com',
      'y.qq.com',
      'c.y.qq.com',
      'u.y.qq.com',
      'y.gtimg.cn',
      'kugou.com',
      'kuwo.cn',
      'gdstudio.xyz',
      'vkeys.cn',
      'qijieya.cn',
      'bilibili.com',
      'douyin.com',
      'migu.cn',
      'haitangw.cc',
      'haitangw.net',
      'workers.dev',
      'spotify.com',
      'youtube.com',
    ];
    for (final value in endpoints.values) {
      if (value is! String) continue;
      final host = Uri.tryParse(value.replaceAll('{host}', 'x'))?.host ?? '';
      if (!value.startsWith('https://') ||
          !allowed.any((d) => host == d || host.endsWith('.$d'))) {
        throw Exception('线路配置校验失败');
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_configKey, jsonEncode(config));
    Api.lineConfig = config;
    return 'v$version';
  }

  /// Published line-config version label, or null when the
  /// check fails. Checking applies nothing.
  static Future<String?> checkLineConfigVersion() async {
    try {
      final config = await _fetchLineConfig();
      return 'v${(config['version'] as num).toInt()}';
    } catch (_) {
      return null;
    }
  }

  /// Latest published release tag, or null when there is none / the
  /// check fails.
  static Future<String?> checkUpdate() async {
    try {
      final json = Api._m(
        await Api._json(
          Uri.parse(
            'https://api.github.com/repos/lauranthao/Soda/releases/latest',
          ),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'Soda',
          },
          timeout: const Duration(seconds: 10),
        ),
      );
      final tag = Api._s(json['tag_name']).trim();
      return tag.isEmpty ? null : tag;
    } catch (_) {
      return null;
    }
  }

  // ------------------------------ matching ------------------------------

  static String _norm(String value) => value.toLowerCase().replaceAll(
        RegExp(
          r'[\s\-_·•/\\()（）\[\]「」『』《》<>:：;；,，.。!！?？'
          "'\"“”‘’&+]",
        ),
        '',
      );

  static bool _artistOverlap(String a, String b) {
    final left =
        a.split(RegExp(r'[/、,&]')).map(_norm).where((e) => e.isNotEmpty);
    final right = b
        .split(RegExp(r'[/、,&]'))
        .map(_norm)
        .where((e) => e.isNotEmpty)
        .toSet();
    return left.any(
      (name) => right.any(
        (other) =>
            name == other || name.contains(other) || other.contains(name),
      ),
    );
  }
}

/// Artist hero artwork from the Apple Music catalog: the
/// tall editorial portrait plus the motion-art HLS loop
/// when the artist has one. Read with the web player's
/// anonymous token, cached until it expires; any failure
/// returns null and the page keeps its existing cover.
/// Only an exact name match counts.
class ArtistHeroArtwork {
  const ArtistHeroArtwork(
      {this.imageUrl, this.videoUrl, this.genre, this.bio});
  final String? imageUrl;
  final String? videoUrl;

  /// Genre line and editorial biography for the artist
  /// info sheet, when the catalog carries them.
  final String? genre;
  final String? bio;
}

abstract final class AppleArtistArtwork {
  static String? _token;
  static DateTime? _tokenExpires;
  static final Map<String, ArtistHeroArtwork?> _cache = {};

  static Future<ArtistHeroArtwork?> fetch(String artistName) async {
    final name = artistName.trim();
    if (name.isEmpty) return null;
    if (_cache.containsKey(name)) return _cache[name];
    ArtistHeroArtwork? result;
    try {
      result = await _lookup(name);
    } catch (_) {
      result = null;
    }
    _cache[name] = result;
    return result;
  }

  static Future<ArtistHeroArtwork?> _lookup(String name) async {
    final token = await _webToken();
    if (token == null) return null;
    final uri = Uri.https('amp-api.music.apple.com',
        '/v1/catalog/cn/search', {
      'term': name,
      'types': 'artists',
      'limit': '5',
      'extend': 'editorialVideo,editorialArtwork',
    });
    final response = await http.get(uri, headers: {
      'Authorization': 'Bearer $token',
      'Origin': 'https://music.apple.com',
      'Referer': 'https://music.apple.com/',
    }).timeout(const Duration(seconds: 6));
    if (response.statusCode != 200) return null;
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    final artists = (((json as Map)['results'] as Map?)?['artists']
        as Map?)?['data'] as List?;
    if (artists == null) return null;
    for (final raw in artists) {
      final attributes = (raw as Map)['attributes'] as Map?;
      if (attributes == null) continue;
      if (_normalized('${attributes['name'] ?? ''}') ==
          _normalized(name)) {
        return parse(attributes.cast<String, dynamic>());
      }
    }
    return null;
  }

  /// Pure parse of one artist's attributes, testable
  /// apart from the network.
  static ArtistHeroArtwork? parse(Map<String, dynamic> attributes) {
    String? videoUrl;
    final video = attributes['editorialVideo'] as Map?;
    for (final key in [
      'motionArtistSquare1x1',
      'motionArtistFullscreen16x9',
      'motionArtistWide16x9',
    ]) {
      final candidate = (video?[key] as Map?)?['video'];
      if (candidate is String && candidate.startsWith('https://')) {
        videoUrl = candidate;
        break;
      }
    }
    String? imageUrl;
    final editorial = attributes['editorialArtwork'] as Map?;
    for (final key in ['centeredFullscreenBackground', 'bannerUber']) {
      imageUrl = _artworkUrl(editorial?[key] as Map?);
      if (imageUrl != null) break;
    }
    imageUrl ??= _artworkUrl(attributes['artwork'] as Map?);
    if (imageUrl == null && videoUrl != null) {
      for (final key in [
        'motionArtistSquare1x1',
        'motionArtistFullscreen16x9',
      ]) {
        imageUrl =
            _artworkUrl((video?[key] as Map?)?['previewFrame'] as Map?);
        if (imageUrl != null) break;
      }
    }
    final genres = (attributes['genreNames'] as List? ?? const [])
        .map((g) => '$g'.trim())
        .where((g) => g.isNotEmpty)
        .toList();
    final notes = attributes['editorialNotes'] as Map?;
    var bio = cleanBio('${notes?['standard'] ?? ''}');
    if (bio.isEmpty) bio = cleanBio('${notes?['short'] ?? ''}');
    if (imageUrl == null &&
        videoUrl == null &&
        genres.isEmpty &&
        bio.isEmpty) {
      return null;
    }
    return ArtistHeroArtwork(
      imageUrl: imageUrl,
      videoUrl: videoUrl,
      genre: genres.isEmpty ? null : genres.join(' / '),
      bio: bio.isEmpty ? null : bio,
    );
  }

  /// Editorial notes arrive with light HTML; the info
  /// sheet shows plain paragraphs.
  static String cleanBio(String text) {
    var out = text;
    for (final tag in ['<br />', '<br/>', '<br>', '</p>']) {
      out = out.replaceAll(tag, '\n\n');
    }
    out = out.replaceAll(RegExp(r'<[^>]+>'), '');
    return out
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n\n');
  }

  static String? _artworkUrl(Map? artwork) {
    final template = artwork?['url'];
    if (template is! String || !template.startsWith('https://')) {
      return null;
    }
    return template.replaceAll('{w}', '1200').replaceAll('{h}', '1200');
  }

  static String _normalized(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]'), '');

  static Future<String?> _webToken() async {
    if (_token != null &&
        _tokenExpires != null &&
        _tokenExpires!.isAfter(DateTime.now())) {
      return _token;
    }
    final page = await http
        .get(Uri.parse('https://music.apple.com/cn/browse'), headers: {
      'User-Agent':
          'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
    }).timeout(const Duration(seconds: 8));
    if (page.statusCode != 200) return null;
    final scripts = RegExp(r'src="([^"]+\.js)"')
        .allMatches(page.body)
        .map((m) => m.group(1)!);
    final jwt = RegExp(r'eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+');
    for (final script in scripts) {
      final url =
          script.startsWith('http') ? script : 'https://music.apple.com$script';
      final js = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 10));
      if (js.statusCode != 200) continue;
      final found = jwt.firstMatch(js.body)?.group(0);
      if (found == null) continue;
      _token = found;
      _tokenExpires = _expiry(found) ??
          DateTime.now().add(const Duration(hours: 1));
      return found;
    }
    return null;
  }

  static DateTime? _expiry(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payload = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = (payload as Map)['exp'];
      if (exp is num) {
        return DateTime.fromMillisecondsSinceEpoch(
            (exp.toInt() - 60) * 1000);
      }
    } catch (_) {}
    return null;
  }
}
