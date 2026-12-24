import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

// ---------------------------------------------------------------------------
// Soda for Android + Windows. Interface follows the iOS build: 12 themes
// plus custom colours (see themes.dart), floating liquid-glass capsules,
// no platform names anywhere in visible copy (lines are 线路一..七).
// ---------------------------------------------------------------------------

part 'api_extra.dart';
part 'lyrics_styles.dart';
part 'extra_pages.dart';
part 'ui30.dart';
part 'themes.dart';
part 'soda30.dart';
part 'soda30_pages.dart';
part 'soda60.dart';
part 'share_link.dart';

/// Default accent (奶油汽水); the active theme's accent is read through
/// context.sodaAccent everywhere else.
const sodaRed = Color(0xFFD94B43);
const sodaVersion = '0.1.1 (build $sodaBuild)';
const sodaBuild = 175;

abstract final class SodaLayout {
  static const inset = 20.0;
  static const trackArtwork = 52.0;
  static const rowHeight = trackArtwork + 16; // 68
  static const contentMaxWidth = 680.0;
  static const cardRadius = 18.0;
  static const coverRadius = 12.0;
  static const controlRadius = 10.0;
  static const sheetRadius = 22.0;
  static const heroCoverRadius = 24.0;
  static const touchTarget = 44.0;
  static const sectionSpacing = 24.0;
  // SodaSpacing scale.
  static const xs = 4.0, sm = 8.0, md = 12.0, lg = 16.0;
  static const xl = 20.0, xxl = 24.0, xxxl = 32.0;

  static double insetFor(double width) =>
      (width * 0.06).clamp(16.0, 28.0).toDouble();
  static double heroSide(double width) {
    final side = [width * 0.78, width - insetFor(width) * 2, 340.0].reduce(min);
    return max(120.0, side);
  }
}

/// iOS adaptiveContent(): full width on phones, capped at 680
/// and centred on wide (desktop / tablet) windows.
class AdaptiveContent extends StatelessWidget {
  const AdaptiveContent({
    super.key,
    required this.child,
    this.maxWidth,
    this.shrinkHeight = false,
  });
  final Widget child;
  final double? maxWidth;

  /// For bottom-anchored overlays: keep the child's own height
  /// instead of expanding to fill the stack.
  final bool shrinkHeight;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: shrinkHeight ? 1 : null,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: maxWidth ?? SodaLayout.contentMaxWidth),
        child: child,
      ),
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.haostudio.soda.audio',
    androidNotificationChannelName: 'Soda 播放',
    androidNotificationOngoing: true,
    androidStopForegroundOnPause: true,
  );
  // Covers decode at display size (cacheWidth at each call site);
  // cap the decoded-image cache so long sessions on low-memory
  // phones and small Windows windows stay bounded.
  PaintingBinding.instance.imageCache
    ..maximumSize = 200
    ..maximumSizeBytes = 64 << 20;
  runApp(const SodaApp());
}

// ------------------------------- models ------------------------------------

enum Line { one, two, three, local }

extension LineName on Line {
  String get label => switch (this) {
        Line.one => '线路一',
        Line.two => '线路二',
        Line.three => '线路三',
        Line.local => '本地',
      };
}

class Song {
  Song({
    required this.name,
    required this.artist,
    this.album = '',
    this.cover,
    this.durationMS = 0,
    required this.line,
    required this.handle,
    this.numericID,
    this.localPath,
  });

  String name;
  String artist;
  String album;
  String? cover;
  int durationMS;
  Line line;
  String handle;
  String? numericID;
  String? localPath;

  String get id => '${line.name}:$handle:$name';
  String get durationText {
    final s = max(durationMS ~/ 1000, 0);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'artist': artist,
        'album': album,
        'cover': cover,
        'durationMS': durationMS,
        'line': line.name,
        'handle': handle,
        'numericID': numericID,
        'localPath': localPath,
      };

  factory Song.fromJson(Map<String, dynamic> j) => Song(
        name: j['name'] as String? ?? '',
        artist: j['artist'] as String? ?? '',
        album: j['album'] as String? ?? '',
        cover: j['cover'] as String?,
        durationMS: (j['durationMS'] as num?)?.toInt() ?? 0,
        line: Line.values.firstWhere(
          (e) => e.name == j['line'],
          orElse: () => Line.local,
        ),
        handle: j['handle'] as String? ?? '',
        numericID: j['numericID'] as String?,
        localPath: j['localPath'] as String?,
      );
}

class Playlist {
  Playlist({required this.id, required this.name, List<Song>? songs})
      : songs = songs ?? [];
  String id;
  String name;
  List<Song> songs;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'songs': songs.map((s) => s.toJson()).toList(),
      };

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        songs: ((j['songs'] as List?) ?? [])
            .map((e) => Song.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// One timed word (or short run) inside a lyric line.
class LyricWord {
  LyricWord(this.text, this.start, this.duration);
  String text;
  final double start;
  final double duration;
  double get end => start + duration;
}

class LyricLine {
  LyricLine(
    this.time,
    this.text, [
    this.translation = '',
    this.romaji = '',
  ]) : end = time;

  LyricLine.timed({
    required this.time,
    required this.end,
    required this.text,
    this.translation = '',
    this.romaji = '',
    this.words,
    this.hasWordTiming = false,
    this.isBackground = false,
  });

  final double time;

  /// When the line's singing ends: the word-timed line duration,
  /// or for a line-timed line the next line's start, capped at
  /// six seconds.
  double end;
  final String text;
  String translation;
  String romaji;

  /// Per-word timings; their text joined is exactly [text]. Null
  /// when the line has nothing to sing.
  List<LyricWord>? words;

  /// True only for service word timing (YRC). Spread line timing
  /// is estimated and must not drive the karaoke wipe.
  bool hasWordTiming = false;

  /// Background-vocal line: rendered smaller and dimmer.
  bool isBackground = false;
}

/// A parsed lyric sheet. [isInstrumental] marks a 纯音乐 marker
/// with no sung lines, distinct from "no lyrics found".
class LyricsSheet {
  const LyricsSheet({this.lines = const [], this.isInstrumental = false});
  final List<LyricLine> lines;
  final bool isInstrumental;
  bool get isEmpty => lines.isEmpty;
}

enum Quality { master, hires, lossless, high, standard }

extension QualityName on Quality {
  String get label => switch (this) {
        Quality.master => '母带',
        Quality.hires => 'Hi-Res',
        Quality.lossless => '无损',
        Quality.high => '高音质',
        Quality.standard => '标准',
      };
  String get detail => switch (this) {
        Quality.master => '超清母带',
        Quality.hires => 'FLAC 24bit',
        Quality.lossless => 'FLAC 无损',
        Quality.high => '320k',
        Quality.standard => '128k',
      };
  bool get isLossless =>
      this == Quality.master ||
      this == Quality.hires ||
      this == Quality.lossless;
}

/// Smart Audio Engine 2.0 policy: quality fallback ladder,
/// stall recovery timing, loudness trim and prefetch gating.
/// Pure functions so the policy is unit-testable.
class SmartAudioEngine {
  static List<Quality> qualityLadder(Quality picked) =>
      Quality.values.sublist(picked.index);

  /// Fallback ladder with duplicate requests removed:
  /// master / Hi-Res / lossless ask the lines for the same
  /// stream, so one lossless-group attempt, then 320k,
  /// then 128k.
  static List<Quality> fallbackLadder(Quality picked) => picked.isLossless
      ? [picked, Quality.high, Quality.standard]
      : qualityLadder(picked);

  static Quality recoveryQuality(Quality picked, int attempt) {
    // Second recovery jumps straight to 320k instead of
    // re-asking for the same lossless stream twice more.
    final ladder = fallbackLadder(picked);
    final step = attempt - 1;
    return ladder[
        step < 0 ? 0 : (step >= ladder.length ? ladder.length - 1 : step)];
  }

  static Duration stallRecoverAfter(int recoveryAttempts) =>
      Duration(seconds: recoveryAttempts > 0 ? 6 : 8);

  static double loudnessGain(Line line) => switch (line) {
        Line.one => 0.92,
        Line.two => 1.0,
        Line.three => 0.95,
        Line.local => 1.0,
      };

  static bool shouldPrefetch({
    required Duration remaining,
    required Duration bufferedAhead,
    required Quality quality,
  }) {
    final lead = quality.isLossless ? 90 : 60;
    return remaining.inSeconds > 0 &&
        remaining.inSeconds <= lead &&
        bufferedAhead.inSeconds >= 12;
  }
}

// -------------------------------- API --------------------------------------

enum ApiErrorKind { timeout, network, http, empty, invalidJson }

/// A classified request failure. [message] is safe to show as-is:
/// it never carries a host name or a raw exception string.
class ApiException implements Exception {
  const ApiException(this.kind, this.message, {this.statusCode});
  final ApiErrorKind kind;
  final String message;
  final int? statusCode;

  bool get isConnectivity =>
      kind == ApiErrorKind.timeout || kind == ApiErrorKind.network;

  @override
  String toString() => message;
}

/// A resolved stream with what it actually is: source
/// route, real tier, bitrate when known. The badge shows
/// the actual tier, never the requested one.
class ResolvedStream {
  const ResolvedStream(this.url, this.source, this.actualQuality, {this.kbps});
  final String url;
  final String source;
  final Quality actualQuality;
  final int? kbps;
}

/// A deterministic refusal (preview, not carried): never
/// retried, and never counted against the line's health.
class DeterministicException implements Exception {
  const DeterministicException(this.message);
  final String message;
  @override
  String toString() => message;
}

class Api {
  /// Applied line configuration (endpoints/enabled/lists), loaded
  /// from the last verified update; empty means built-in defaults.
  static Map<String, dynamic> lineConfig = {};
  static String ep(String name, String fallback,
      {String? id, String? mid, String? host}) {
    final endpoints = lineConfig['endpoints'];
    var value = fallback;
    if (endpoints is Map && endpoints[name] is String) {
      final candidate = endpoints[name] as String;
      if (candidate.startsWith('https://')) value = candidate;
    }
    if (id != null) value = value.replaceAll('{id}', id);
    if (mid != null) value = value.replaceAll('{mid}', mid);
    if (host != null) value = value.replaceAll('{host}', host);
    return value;
  }

  static bool lineEnabled(String name) {
    final enabled = lineConfig['enabled'];
    if (enabled is Map && enabled[name] is bool) return enabled[name] as bool;
    return true;
  }

  static const _wyHeaders = {'Referer': 'https://music.163.com/'};
  static const _txHeaders = {'Referer': 'https://y.qq.com/'};

  /// Test seam: replaces the per-request client factory.
  @visibleForTesting
  static http.Client Function()? debugClientFactory;

  static http.Client _newClient() =>
      debugClientFactory?.call() ?? http.Client();

  @visibleForTesting
  static Future<dynamic> debugJson(Uri url,
          {Duration timeout = const Duration(seconds: 6)}) =>
      _json(url, timeout: timeout);

  /// One request, one client, always released. The timeout covers
  /// connecting, sending and reading the whole body: a body that
  /// stalls mid-stream times out instead of hanging forever, and
  /// closing the client aborts whatever is still in flight.
  static Future<dynamic> _json(
    Uri url, {
    Map<String, String>? headers,
    String method = 'GET',
    Object? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final text = await _text(
      url,
      headers: headers,
      method: method,
      body: body,
      timeout: timeout,
    );
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const ApiException(ApiErrorKind.invalidJson, '线路返回内容异常');
    }
  }

  // Per-host concurrency limit + circuit breaker: parallel
  // races must not trip risk control, and a host answering
  // 429 / repeated 5xx cools down while races route around
  // it. Song problems (403/404) never count against a host.
  static final _hostInFlight = <String, int>{};
  static final _hostFailures = <String, int>{};
  static final _hostCooldownUntil = <String, DateTime>{};

  static Future<T> _gated<T>(Uri url, Future<T> Function() work) async {
    final host = url.host;
    if (host.isEmpty) return work();
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (true) {
      final until = _hostCooldownUntil[host];
      if (until != null && until.isAfter(DateTime.now())) {
        throw const ApiException(ApiErrorKind.http, '线路繁忙，稍后再试',
            statusCode: 429);
      }
      final current = _hostInFlight[host] ?? 0;
      if (current < 3) {
        _hostInFlight[host] = current + 1;
        break;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const ApiException(ApiErrorKind.http, '线路繁忙，稍后再试',
            statusCode: 429);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    try {
      final value = await work();
      _hostFailures[host] = 0;
      return value;
    } on ApiException catch (e) {
      final code = e.statusCode ?? 0;
      if (code == 429) {
        _hostCooldownUntil[host] =
            DateTime.now().add(const Duration(seconds: 20));
      } else if (code >= 500 || e.isConnectivity) {
        final count = (_hostFailures[host] ?? 0) + 1;
        _hostFailures[host] = count;
        if (count >= 4) {
          _hostCooldownUntil[host] = DateTime.now()
              .add(Duration(seconds: count * 4 > 60 ? 60 : count * 4));
          _hostFailures[host] = 0;
        }
      }
      rethrow;
    } finally {
      _hostInFlight[host] = ((_hostInFlight[host] ?? 1) - 1).clamp(0, 99);
    }
  }

  /// A manual tap clears failure memory.
  static void clearFailureMemory() {
    _hostCooldownUntil.clear();
    _hostFailures.clear();
  }

  static Future<String> _text(
    Uri url, {
    Map<String, String>? headers,
    String method = 'GET',
    Object? body,
    Duration timeout = const Duration(seconds: 6),
  }) =>
      _gated(
          url,
          () => _textInner(url,
              headers: headers, method: method, body: body, timeout: timeout));

  static Future<String> _textInner(
    Uri url, {
    Map<String, String>? headers,
    String method = 'GET',
    Object? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final req = http.Request(method, url);
    if (headers != null) req.headers.addAll(headers);
    if (body != null) req.body = body is String ? body : jsonEncode(body);
    final client = _newClient();
    try {
      final text = await () async {
        final res = await client.send(req);
        final bodyText = await res.stream.bytesToString();
        if (res.statusCode != 200) {
          throw ApiException(
            ApiErrorKind.http,
            '线路暂时不可用（${res.statusCode}）',
            statusCode: res.statusCode,
          );
        }
        return bodyText;
      }()
          .timeout(timeout);
      if (text.trim().isEmpty) {
        throw const ApiException(ApiErrorKind.empty, '线路没有返回内容');
      }
      return text;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(ApiErrorKind.timeout, '网络超时，检查后重试');
    } on SocketException {
      throw const ApiException(ApiErrorKind.network, '网络不给力，检查后重试');
    } on HandshakeException {
      throw const ApiException(ApiErrorKind.network, '网络不给力，检查后重试');
    } on http.ClientException {
      throw const ApiException(ApiErrorKind.network, '网络不给力，检查后重试');
    } finally {
      client.close();
    }
  }

  static String _s(dynamic v) => v == null ? '' : '$v';
  static int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
  static List<dynamic> _l(dynamic v) => v is List ? v : const [];
  static Map<String, dynamic> _m(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : const {};

  /// Unified search: three lines in parallel, line two first (same
  /// order as the iOS build), duplicates removed.
  static Future<List<Song>> search(String keyword) async =>
      (await searchTracked(keyword)).$1;

  /// Same merge as [search], plus whether every line failed —
  /// an all-lines failure is a network failure, not an empty
  /// result, and the search page must be able to tell them apart.
  static Future<(List<Song>, bool)> searchTracked(String keyword) async {
    var failures = 0;
    Future<List<Song>> guard(Future<List<Song>> f) => f.catchError((_) {
          failures++;
          return <Song>[];
        });
    final results = await Future.wait([
      guard(_qq(keyword)),
      guard(_netease(keyword)),
      guard(_kugou(keyword)),
    ]);
    return (mergeSearchResults(results), failures == 3);
  }

  /// Merges per-line results in order. Only the exact same entry
  /// (same line, same handle, same title) is dropped: the same
  /// song on another line, or another version under a different
  /// handle or title, is a different playable entry and stays.
  @visibleForTesting
  static List<Song> mergeSearchResults(List<List<Song>> groups) {
    final seen = <String>{};
    final out = <Song>[];
    for (final group in groups) {
      for (final song in group) {
        if (seen.add(song.id)) out.add(song);
      }
    }
    return out;
  }

  static Future<List<Song>> _netease(String keyword) async {
    final url = Uri.parse(
            Api.ep('wySearch', 'https://music.163.com/api/cloudsearch/pc'))
        .replace(
      queryParameters: {
        's': keyword,
        'type': '1',
        'offset': '0',
        'limit': '30',
      },
    );
    final json = _m(await _json(url, headers: _wyHeaders));
    return _l(_m(json['result'])['songs'])
        .map((raw) {
          final item = _m(raw);
          final album = _m(item['album'] ?? item['al']);
          final artists = _l(
            item['artists'] ?? item['ar'],
          ).map((a) => _s(_m(a)['name'])).join(' / ');
          final pic = _s(album['picUrl']);
          return Song(
            name: _s(item['name']),
            artist: artists,
            album: _s(album['name']),
            cover: pic.isEmpty ? null : pic,
            durationMS: _i(item['duration'] ?? item['dt']),
            line: Line.one,
            handle: _s(item['id']),
          );
        })
        .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
        .toList();
  }

  static Future<List<Song>> _qq(String keyword) async {
    final payload = {
      'comm': {
        'ct': 11,
        'cv': '1003006',
        'v': '1003006',
        'tmeAppID': 'qqmusiclight',
        'nettype': 'NETWORK_WIFI',
        'udid': '0',
        'uid': '0',
      },
      'req_0': {
        'module': 'music.search.SearchCgiService',
        'method': 'DoSearchForQQMusicLite',
        'param': {
          'search_id': '${100000000000000000 + Random().nextInt(899999999)}',
          'remoteplace': 'search.android.keyboard',
          'query': keyword,
          'search_type': 7,
          'num_per_page': 30,
          'page_num': 1,
          'highlight': 0,
          'nqc_flag': 0,
          'page_id': 1,
          'grp': 1,
        },
      },
    };
    final json = _m(
      await _json(
        Uri.parse(Api.ep('musicu', 'https://u.y.qq.com/cgi-bin/musicu.fcg')),
        method: 'POST',
        body: payload,
        headers: const {
          'Content-Type': 'application/json',
          'User-Agent': 'okhttp/3.14.9',
          'Referer': 'https://y.qq.com/',
          'Cookie': 'tmeLoginType=-1',
        },
      ),
    );
    final list = _l(_m(_m(_m(json['req_0'])['data'])['body'])['item_song']);
    return list
        .map((raw) {
          final item = _m(raw);
          final album = _m(item['album']);
          final albumMid = _s(album['mid']);
          final name =
              _s(item['name']).isEmpty ? _s(item['title']) : _s(item['name']);
          return Song(
            name: name,
            artist: _l(
              item['singer'],
            ).map((a) => _s(_m(a)['name'])).join(' / '),
            album: _s(album['name']),
            cover: albumMid.isEmpty
                ? null
                : Api.ep('qqCover',
                    'https://y.gtimg.cn/music/photo_new/T002R500x500M000{mid}.jpg',
                    mid: albumMid),
            durationMS: _i(item['interval']) * 1000,
            line: Line.two,
            handle: _s(item['mid']),
            numericID: _s(item['id']),
          );
        })
        .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
        .toList();
  }

  static Future<List<Song>> _kugou(String keyword) async {
    final url = Uri.parse(
            Api.ep('kgSearch', 'https://songsearch.kugou.com/song_search_v2'))
        .replace(
      queryParameters: {'keyword': keyword, 'page': '1', 'pagesize': '30'},
    );
    final json = _m(await _json(url));
    return _l(_m(json['data'])['lists'])
        .map((raw) {
          final item = _m(raw);
          final cover = _s(item['Image']).replaceAll('{size}', '400');
          return Song(
            name: _s(item['SongName']),
            artist: _s(item['SingerName']),
            album: _s(item['AlbumName']),
            cover: cover.isEmpty ? null : cover,
            durationMS: _i(item['Duration']) * 1000,
            line: Line.three,
            handle: _s(item['FileHash']),
          );
        })
        .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
        .toList();
  }

  static Future<List<String>> hotSearch() async {
    try {
      final json = _m(
        await _json(
          Uri.parse(Api.ep('hot', 'https://music.163.com/api/search/hot')),
          headers: _wyHeaders,
          timeout: const Duration(seconds: 5),
        ),
      );
      return _l(_m(json['result'])['hots'])
          .map((e) => _s(_m(e)['first']))
          .where((e) => e.isNotEmpty)
          .take(10)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  // ------------------------------ resolve --------------------------------

  /// Native and same-song lines hedge in parallel for
  /// every platform; one total budget bounds the whole
  /// resolve, and concurrent resolves of the same song at
  /// the same tier share one in-flight task.
  static final _inFlight = <String, Future<ResolvedStream>>{};

  static Future<String> resolve(Song song, Quality quality) async =>
      (await resolveDetailed(song, quality)).url;

  static Future<ResolvedStream> resolveDetailed(Song song, Quality quality) {
    if (song.localPath != null && File(song.localPath!).existsSync()) {
      return Future.value(ResolvedStream(song.localPath!, 'local', quality));
    }
    final key = '${song.id}|${quality.name}';
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = _hedged(
      () => _nativeResolve(song, quality),
      () => _crossResolve(song, quality),
      delay: const Duration(milliseconds: 400),
    ).timeout(const Duration(seconds: 15),
        onTimeout: () => throw Exception('解析超时，换条线路试试'));
    _inFlight[key] = future;
    future.then((_) {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    }, onError: (_) {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    });
    return future;
  }

  static Future<ResolvedStream> _nativeResolve(Song song, Quality quality) {
    switch (song.line) {
      case Line.one:
        return _resolveWy(song.handle, quality, song.durationMS);
      case Line.two:
        return _resolveQq(song, quality);
      case Line.three:
        final levels = quality == Quality.master
            ? ['jymaster', 'lossless', 'exhigh', 'standard']
            : quality == Quality.standard
                ? ['standard']
                : quality == Quality.high
                    ? ['exhigh', 'hq', 'standard']
                    : ['lossless', 'exhigh', 'hq', 'standard'];
        return _hedgedChain([
          for (final level in levels)
            () =>
                _parser('kg', song.handle, level, durationMS: song.durationMS),
        ]);
      case Line.local:
        throw Exception('本地文件不存在');
    }
  }

  /// First success wins; the second attempt starts after a short
  /// hedge so quality preference survives a slow first line.
  static Future<ResolvedStream> _hedged(
    Future<ResolvedStream> Function() first,
    Future<ResolvedStream> Function() second, {
    Duration delay = const Duration(milliseconds: 600),
  }) {
    final completer = Completer<ResolvedStream>();
    var pending = 2;
    Object? lastError;
    void run(Future<ResolvedStream> Function() attempt) {
      attempt().then((value) {
        if (!completer.isCompleted) completer.complete(value);
      }).catchError((Object e) {
        lastError = e;
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.completeError(lastError ?? Exception('解析失败'));
        }
      });
    }

    run(first);
    Future.delayed(delay, () {
      if (!completer.isCompleted) run(second);
    });
    return completer.future;
  }

  static Future<ResolvedStream> _hedgedChain(
    List<Future<ResolvedStream> Function()> attempts, {
    Duration delay = const Duration(milliseconds: 600),
  }) {
    if (attempts.isEmpty) throw Exception('没有可用的解析线路');
    if (attempts.length == 1) return attempts.first();
    final completer = Completer<ResolvedStream>();
    var started = 0;
    var finished = 0;
    Object? lastError;
    void startNext() {
      if (started >= attempts.length || completer.isCompleted) return;
      final attempt = attempts[started++];
      attempt().then((value) {
        if (!completer.isCompleted) completer.complete(value);
      }).catchError((Object e) {
        lastError = e;
        finished++;
        // A fast refusal hands over to the backup at once
        // instead of waiting out the stagger.
        startNext();
        if (finished >= attempts.length && !completer.isCompleted) {
          completer.completeError(lastError ?? Exception('解析失败'));
        }
      });
    }

    startNext();
    for (var i = 1; i < attempts.length; i++) {
      Future<void>.delayed(delay * i, () {
        if (started == i) startNext();
      });
    }
    return completer.future;
  }

  static Future<ResolvedStream> _raceFirst(
    List<Future<ResolvedStream> Function()> attempts,
  ) {
    if (attempts.isEmpty) throw Exception('没有可用的解析线路');
    final completer = Completer<ResolvedStream>();
    var pending = attempts.length;
    Object? lastError;
    for (final attempt in attempts) {
      attempt().then((value) {
        if (!completer.isCompleted) completer.complete(value);
      }).catchError((Object e) {
        lastError = e;
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.completeError(lastError ?? Exception('解析失败'));
        }
      });
    }
    return completer.future;
  }

  /// One preview rule for every line, by playable-length
  /// ratio first; a low-bitrate full song passes.
  @visibleForTesting
  static bool isPreview({
    double? bytes,
    int? streamDurationMS,
    required int expectedDurationMS,
    double? declaredKbps,
  }) {
    if (expectedDurationMS <= 0) return false;
    if (streamDurationMS != null &&
        streamDurationMS > 0 &&
        streamDurationMS < expectedDurationMS * 0.8) {
      return true;
    }
    if (bytes == null || bytes <= 0) return false;
    final impliedKbps = bytes * 8 / expectedDurationMS;
    if (declaredKbps != null && declaredKbps > 0 && declaredKbps <= 320) {
      return impliedKbps / declaredKbps < 0.75;
    }
    return impliedKbps < 40;
  }

  /// Size floor per level: routes without a duration field
  /// still cannot pass a preview stub off as lossless.
  @visibleForTesting
  static bool belowLevelFloor({
    double? bytes,
    int? streamDurationMS,
    required int expectedDurationMS,
    required String level,
  }) {
    final floor = switch (level) {
      'lossless' || 'jymaster' => 256.0,
      'exhigh' || 'hq' => 96.0,
      _ => 0.0,
    };
    if (floor == 0 || bytes == null || bytes <= 0) return false;
    final referenceMS =
        expectedDurationMS > 0 ? expectedDurationMS : (streamDurationMS ?? 0);
    if (referenceMS <= 0) return false;
    return bytes * 8 / referenceMS < floor;
  }

  static Quality _qualityForKbps(double kbps) => kbps >= 900
      ? Quality.lossless
      : kbps >= 256
          ? Quality.high
          : Quality.standard;

  static Map<String, String> _cdnHeaders(Uri url) {
    final host = url.host;
    final headers = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
    };
    if (host.contains('126.net') || host.contains('music.163')) {
      headers['Referer'] = 'https://music.163.com/';
    } else if (host.contains('qq.com') || host.contains('gtimg.cn')) {
      headers['Referer'] = 'https://y.qq.com/';
    } else if (host.contains('kugou')) {
      headers['Referer'] = 'https://www.kugou.com/';
    } else if (host.contains('kuwo')) {
      headers['Referer'] = 'https://www.kuwo.cn/';
    } else if (host.contains('migu')) {
      headers['Referer'] = 'https://music.migu.cn/';
    } else if (host.contains('douyin') || host.contains('byteimg')) {
      headers['Referer'] = 'https://www.douyin.com/';
    } else if (host.contains('bilivideo')) {
      headers['Referer'] = 'https://www.bilibili.com/';
    } else if (host.isNotEmpty) {
      headers['Referer'] = 'https://$host/';
    }
    return headers;
  }

  /// Winner verification: a two-byte range probe proves the
  /// CDN serves the address and its size proves the full
  /// song, before the address is declared the winner. On
  /// 403, header variants retry before giving up.
  static Future<double?> _verified(
    String address, {
    int expectedDurationMS = 0,
    double? declaredKbps,
  }) async {
    final url = Uri.parse(address);
    var headers = _cdnHeaders(url)..['Range'] = 'bytes=0-1';
    Object? last;
    for (var variant = 0; variant < 3; variant++) {
      final client = _newClient();
      try {
        final req = http.Request(variant == 2 ? 'HEAD' : 'GET', url)
          ..headers.addAll(headers)
          ..followRedirects = true;
        final res = await _gated(
          url,
          () => client.send(req).timeout(const Duration(seconds: 3)),
        );
        await res.stream.drain<void>().catchError((_) {});
        if (res.statusCode == 200 || res.statusCode == 206) {
          double? total;
          final range = res.headers['content-range'];
          if (range != null && range.contains('/')) {
            total = double.tryParse(range.split('/').last);
          } else if (res.statusCode == 200 && (res.contentLength ?? 0) > 0) {
            total = res.contentLength!.toDouble();
          }
          if (isPreview(
            bytes: total,
            expectedDurationMS: expectedDurationMS,
            declaredKbps: declaredKbps,
          )) {
            throw const DeterministicException('解析线路只给了试听片段');
          }
          return total;
        }
        if (res.statusCode == 403 && variant < 2) {
          last = const DeterministicException('播放地址被拒绝');
          if (variant == 0) {
            headers = _cdnHeaders(url)
              ..['Range'] = 'bytes=0-1'
              ..['User-Agent'] =
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36'
              ..['Referer'] = 'https://${url.host}/';
          } else {
            headers = _cdnHeaders(url);
          }
          continue;
        }
        if (res.statusCode == 404 ||
            res.statusCode == 410 ||
            res.statusCode == 416) {
          throw const DeterministicException('播放地址已失效');
        }
        throw ApiException(ApiErrorKind.http, '播放地址验活失败（${res.statusCode}）',
            statusCode: res.statusCode);
      } on DeterministicException {
        rethrow;
      } catch (e) {
        last = e;
        if (variant == 2) rethrow;
      } finally {
        client.close();
      }
    }
    throw last ?? Exception('播放地址验活失败');
  }

  /// Mainland parser first, meting backup (320k ceiling,
  /// hedged behind as an explicit downgrade), the blocked
  /// mirror last.
  static Future<ResolvedStream> _resolveWy(
    String id,
    Quality quality,
    int durationMS,
  ) {
    Future<ResolvedStream> parser() => _parser(
          'wy',
          id,
          quality == Quality.master ? 'jymaster' : 'lossless',
          durationMS: durationMS,
        );
    if (quality == Quality.master) {
      return _hedged(
        parser,
        () => _raceFirst([
          () => _parser('wy', id, 'lossless', durationMS: durationMS),
          () => _metingWy(id, durationMS),
          () => _mirrorWy(id, quality, durationMS),
        ]),
      );
    }
    return _hedgedChain([
      parser,
      () => _metingWy(id, durationMS),
      () => _mirrorWy(id, quality, durationMS),
    ], delay: const Duration(milliseconds: 450));
  }

  /// Backup line: 302 straight to the official CDN, full
  /// 320k stream (verified 2026-12-21).
  static Future<ResolvedStream> _metingWy(String id, int durationMS) async {
    final url = Uri.parse(Api.ep('meting', 'https://api.qijieya.cn/meting/'))
        .replace(queryParameters: {
      'server': 'netease',
      'type': 'url',
      'id': id,
    });
    final client = _newClient();
    try {
      final req = http.Request('GET', url)
        ..headers.addAll(const {
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
          'Referer': 'https://api.qijieya.cn/',
        })
        ..followRedirects = false;
      final res = await _gated(
        url,
        () => client.send(req).timeout(const Duration(seconds: 6)),
      );
      await res.stream.drain<void>().catchError((_) {});
      final location = res.headers['location'];
      if (location == null || location.isEmpty) {
        throw const DeterministicException('解析线路没有给出播放地址');
      }
      final address = location.replaceFirst('http://', 'https://');
      final total = await _verified(address, expectedDurationMS: durationMS);
      final kbps = durationMS > 0 && (total ?? 0) > 0
          ? (total! * 8 / durationMS).round()
          : 320;
      return ResolvedStream(address, 'meting', _qualityForKbps(kbps.toDouble()),
          kbps: kbps);
    } finally {
      client.close();
    }
  }

  /// Tier ladder races in parallel; deterministic refusals
  /// are never serially retried.
  static Future<ResolvedStream> _mirrorWy(
    String id,
    Quality quality,
    int durationMS,
  ) {
    final wanted = switch (quality) {
      Quality.master || Quality.hires || Quality.lossless => '999',
      Quality.high => '320',
      Quality.standard => '128',
    };
    final ladder = <String>[];
    for (final br in [wanted, '999', '320', '128']) {
      if (int.parse(br) <= int.parse(wanted) && !ladder.contains(br)) {
        ladder.add(br);
      }
    }
    return _raceFirst([
      for (final br in ladder)
        () async {
          final url = Uri.parse(
                  Api.ep('mirror', 'https://music-api.gdstudio.xyz/api.php'))
              .replace(queryParameters: {
            'types': 'url',
            'source': 'netease',
            'id': id,
            'br': br,
          });
          final json = _m(
            await _json(url, timeout: const Duration(seconds: 3)),
          );
          final address = _s(json['url']);
          final rate = _i(json['br']);
          final size = _i(json['size']);
          if (address.isEmpty || rate < 96) {
            throw const DeterministicException('解析线路没有给出播放地址');
          }
          if (isPreview(
            bytes: size > 0 ? size.toDouble() : null,
            expectedDurationMS: durationMS,
            declaredKbps: rate.toDouble(),
          )) {
            throw const DeterministicException('解析线路只给了试听片段');
          }
          final resolved = address.replaceFirst('http://', 'https://');
          await _verified(resolved,
              expectedDurationMS: durationMS, declaredKbps: rate.toDouble());
          return ResolvedStream(
              resolved, 'mirror', _qualityForKbps(rate.toDouble()),
              kbps: rate);
        },
    ]);
  }

  /// Durations arrive as "5分19秒", "05:19" or plain seconds.
  @visibleForTesting
  static int parseDurationMS(String text) {
    final trimmed = text.trim();
    if (trimmed.contains(':')) {
      final parts = trimmed.split(':').map(double.tryParse).toList();
      if (parts.length == 2 || parts.length == 3) {
        var seconds = 0.0;
        for (final part in parts) {
          if (part == null) return 0;
          seconds = seconds * 60 + part;
        }
        return (seconds * 1000).round();
      }
      return 0;
    }
    var seconds = 0;
    var found = false;
    for (final m in RegExp(r'(\d+)\s*(时|分|秒)').allMatches(trimmed)) {
      final value = int.parse(m.group(1)!);
      seconds += switch (m.group(2)) {
        '时' => value * 3600,
        '分' => value * 60,
        _ => value,
      };
      found = true;
    }
    if (found) return seconds * 1000;
    final plain = double.tryParse(trimmed) ?? 0;
    if (plain <= 0) return 0;
    return plain > 3600 ? plain.round() : (plain * 1000).round();
  }

  static double _parseByteCount(String text) {
    final parts = text.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return 0;
    final value = double.tryParse(parts.first) ?? 0;
    final unit = parts.length > 1 ? parts[1].toUpperCase() : 'B';
    return value *
        switch (unit) {
          'KB' => 1024,
          'MB' => 1024 * 1024,
          'GB' => 1024 * 1024 * 1024,
          _ => 1,
        };
  }

  static Future<ResolvedStream> _parser(
    String platform,
    String id,
    String level, {
    int durationMS = 0,
  }) {
    const hosts = ['music.haitangw.cc', 'musicapi.haitangw.net'];
    final path = switch (platform) {
      'kg' => 'kg_song_kw.php',
      'kw' => 'kw.php',
      _ => 'wy.php',
    };
    Future<ResolvedStream> one(String host) async {
      final url = Uri.parse(
        'https://$host/music/$path',
      ).replace(queryParameters: {'type': 'json', 'id': id, 'level': level});
      final json = _m(await _json(
        url,
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
          'Referer': 'https://music.haitangw.cc/',
        },
        timeout: const Duration(seconds: 6),
      ));
      final data = _m(json['data']);
      final address = _s(data['url']);
      if (_i(json['code']) != 200 || address.isEmpty) {
        throw const DeterministicException('解析线路没有给出播放地址');
      }
      final streamMS = parseDurationMS(_s(data['duration']));
      final bytes = _parseByteCount(_s(data['size']));
      if (level == 'jymaster') {
        final quality = _s(data['quality']);
        if (!quality.contains('母带') ||
            streamMS <= 0 ||
            bytes <= 0 ||
            bytes * 8 / streamMS < 400 ||
            isPreview(
              bytes: bytes,
              streamDurationMS: streamMS,
              expectedDurationMS: durationMS,
            )) {
          throw const DeterministicException('这首歌没有母带档');
        }
      } else if (isPreview(
            bytes: bytes > 0 ? bytes : null,
            streamDurationMS: streamMS > 0 ? streamMS : null,
            expectedDurationMS: durationMS,
          ) ||
          belowLevelFloor(
            bytes: bytes > 0 ? bytes : null,
            streamDurationMS: streamMS > 0 ? streamMS : null,
            expectedDurationMS: durationMS,
            level: level,
          )) {
        throw const DeterministicException('解析线路只给了试听片段');
      }
      final resolved = address.replaceFirst('http://', 'https://');
      await _verified(resolved, expectedDurationMS: durationMS);
      final actual = switch (level) {
        'jymaster' => Quality.master,
        'lossless' => Quality.lossless,
        'exhigh' || 'hq' => Quality.high,
        _ => Quality.standard,
      };
      final kbps =
          streamMS > 0 && bytes > 0 ? (bytes * 8 / streamMS).round() : null;
      return ResolvedStream(resolved, 'parser-$platform', actual, kbps: kbps);
    }

    return _raceFirst([for (final host in hosts) () => one(host)])
        .catchError((Object e) async {
      // Deterministic refusals are not retried.
      if (e is DeterministicException) throw e;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return _raceFirst([for (final host in hosts) () => one(host)]);
    });
  }

  static Future<ResolvedStream> _resolveQq(Song song, Quality quality) {
    const ladder = {
      Quality.master: ['14', '10', '8', '6'],
      Quality.hires: ['14', '10', '8', '6'],
      Quality.lossless: ['10', '8', '6'],
      Quality.high: ['8', '6'],
      Quality.standard: ['6'],
    };
    final id = (song.numericID != null && song.numericID!.isNotEmpty)
        ? song.numericID!
        : song.handle;
    return _raceFirst([
      for (final tier in ladder[quality]!)
        () async {
          // Intermittent per-song/per-tier risk control: the
          // same request refused now succeeds seconds later.
          Object? last;
          for (var retry = 0; retry < 3; retry++) {
            if (retry > 0) {
              await Future<void>.delayed(Duration(milliseconds: 900 * retry));
            }
            try {
              final url = Uri.parse(
                Api.ep(
                    'qqPublic', 'https://api.vkeys.cn/music/tencent/song/link'),
              ).replace(queryParameters: {'id': id, 'quality': tier});
              final json = _m(
                await _json(
                  url,
                  headers: const {'User-Agent': 'Mozilla/5.0'},
                  timeout: const Duration(seconds: 5),
                ),
              );
              final data = _m(json['data']);
              final address = _s(data['url']);
              final kbps = int.tryParse(
                      _s(data['kbps']).replaceAll(RegExp(r'\D'), '')) ??
                  0;
              if (_i(json['code']) != 0 || address.isEmpty) {
                throw const DeterministicException('解析线路没有给出播放地址');
              }
              if (kbps > 0 && kbps < 40) {
                throw const DeterministicException('解析线路只给了试听片段');
              }
              final resolved = address.replaceFirst('http://', 'https://');
              await _verified(resolved,
                  expectedDurationMS: song.durationMS,
                  declaredKbps: kbps > 0 ? kbps.toDouble() : null);
              final actual = switch (tier) {
                '14' => Quality.hires,
                '10' => Quality.lossless,
                '8' => Quality.high,
                _ => Quality.standard,
              };
              return ResolvedStream(resolved, 'qq-public', actual,
                  kbps: kbps > 0 ? kbps : null);
            } on DeterministicException catch (e) {
              if (e.message.contains('试听')) rethrow;
              last = e;
            } catch (e) {
              last = e;
            }
          }
          throw last ?? Exception('解析线路没有给出播放地址');
        },
    ]);
  }

  static Future<List<Song>> _kuwo(String keyword) async {
    final url =
        Uri.parse(Api.ep('kwSearch', 'https://search.kuwo.cn/r.s')).replace(
      queryParameters: {
        'all': keyword,
        'ft': 'music',
        'itemset': 'web_2013',
        'client': 'kt',
        'pn': '0',
        'rn': '30',
        'rformat': 'json',
        'encoding': 'utf8',
      },
    );
    final body = await _text(
      url,
      headers: const {
        'User-Agent': 'Mozilla/5.0',
        'Referer': 'https://www.kuwo.cn/',
      },
      timeout: const Duration(seconds: 5),
    );
    final pattern = RegExp(
      r"'SONGNAME':'([^']*)'[\s\S]*?'ARTIST':'([^']*)'[\s\S]*?'DURATION':'([^']*)'[\s\S]*?'MUSICRID':'MUSIC_(\d+)'",
    );
    return [
      for (final m in pattern.allMatches(body))
        Song(
          name: m.group(1)!.replaceAll('&nbsp;', ' '),
          artist: m.group(2)!.replaceAll('&', ' / '),
          durationMS: (int.tryParse(m.group(3)!) ?? 0) * 1000,
          line: Line.three,
          handle: 'kw:${m.group(4)}',
        ),
    ].where((s) => s.name.isNotEmpty).toList();
  }

  static Future<ResolvedStream> _resolveKuwo(String rid, Quality quality,
      {int durationMS = 0}) {
    final level = switch (quality) {
      Quality.master || Quality.hires || Quality.lossless => 'lossless',
      Quality.high => 'hq',
      Quality.standard => 'standard',
    };
    return _hedgedChain([
      for (final one in {level, 'hq', 'standard'})
        () => _parser('kw', rid, one, durationMS: durationMS),
    ]);
  }

  @visibleForTesting
  static List<String> splitArtists(String artist) {
    var value = artist;
    for (final marker in [
      ' feat. ',
      ' feat ',
      ' ft. ',
      ' ft ',
      ' featuring '
    ]) {
      value = value.replaceAll(
        RegExp(RegExp.escape(marker), caseSensitive: false),
        ',',
      );
    }
    return value
        .split(RegExp(r'[/&、,，;；]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  @visibleForTesting
  static Set<String> versionMarkers(String title) {
    final lowered = title.toLowerCase();
    // Word boundaries: "Alive" is not a live take.
    bool word(String value) =>
        RegExp('(?<![a-z])$value(?![a-z])').hasMatch(lowered);
    return {
      if (word('live') || lowered.contains('现场') || lowered.contains('演唱会'))
        'live',
      if (lowered.contains('翻唱') || word('cover')) 'cover',
      if (lowered.contains('伴奏') ||
          word('instrumental') ||
          lowered.contains('纯音乐'))
        'backing',
      if (word('remix') || lowered.contains('混音') || lowered.contains('dj版'))
        'remix',
      if (word('acoustic') || lowered.contains('不插电')) 'acoustic',
      if (word('demo')) 'demo',
      if (lowered.contains('加速') || lowered.contains('减速')) 'speed',
    };
  }

  static String _cleanTitle(String name, String artist) {
    var title = name.trim();
    for (final one in splitArtists(artist)) {
      if (title.toLowerCase().startsWith(one.toLowerCase())) {
        final rest = title
            .substring(one.length)
            .replaceFirst(RegExp(r'^[\s\-–—:：|]+'), '');
        if (rest.isNotEmpty) title = rest;
        break;
      }
    }
    for (final pattern in [
      r'\([^)]*\)',
      r'\[[^\]]*\]',
      r'【[^】]*】',
      r'\s*[-–—]\s*(remaster.*|official.*|music video.*|lyric.*|audio.*|mv|hd|4k|live at.*)$',
      r'\s+(feat\.?|ft\.?|featuring)\s+.*$',
      r'\s+(official\s+)?(music\s+)?(video|audio|mv|lyrics?|visualizer)\s*$',
      r'\s+(歌词版|官方版|高清版|完整版)\s*$',
    ]) {
      title = title.replaceAll(
        RegExp(pattern, caseSensitive: false),
        '',
      );
    }
    final cleaned =
        title.replaceAll(RegExp(r'^[\s\-–—:：|]+|[\s\-–—:：|]+$'), '');
    return cleaned.isEmpty ? name : cleaned;
  }

  @visibleForTesting
  static String normalizeTitle(String value) => value.toLowerCase().replaceAll(
      RegExp(r'[\s\-—_·・,，。!！?？:：;；'
          "'"
          r'"“”‘’()（）\[\]【】]'),
      '');

  @visibleForTesting
  static bool sameRecording(Song candidate, Song want) {
    if (normalizeTitle(_cleanTitle(candidate.name, want.artist)) !=
        normalizeTitle(_cleanTitle(want.name, want.artist))) {
      return false;
    }
    final a = versionMarkers(candidate.name);
    final b = versionMarkers(want.name);
    if (a.length != b.length || !a.containsAll(b)) return false;
    final wantArtists = splitArtists(want.artist).map(normalizeTitle).toSet();
    final gotArtists =
        splitArtists(candidate.artist).map(normalizeTitle).toSet();
    if (wantArtists.isNotEmpty &&
        wantArtists.intersection(gotArtists).isEmpty) {
      return false;
    }
    if (want.durationMS > 0 && candidate.durationMS > 0) {
      final diff = (candidate.durationMS - want.durationMS).abs();
      // Tier 3: exact title + exact artist + same version
      // words may differ by up to 18 s; beyond 8 s the
      // artist must agree exactly (checked above).
      if (diff > 18000) return false;
    }
    return true;
  }

  static Future<ResolvedStream> _crossResolve(
      Song song, Quality quality) async {
    final cleanName = _cleanTitle(song.name, song.artist);
    final keywords = <String>{
      for (final one in splitArtists(song.artist)) '$cleanName $one',
      cleanName,
      if (cleanName != song.name) song.name,
    }.where((e) => e.trim().isNotEmpty).toList();
    final tried = <String>{'${song.line.name}:${song.handle}'};
    Object? last;
    for (final keyword in keywords) {
      final groups = await Future.wait([
        _netease(keyword).catchError((_) => <Song>[]),
        _qq(keyword).catchError((_) => <Song>[]),
        _kugou(keyword).catchError((_) => <Song>[]),
        _kuwo(keyword).catchError((_) => <Song>[]),
      ]);
      final candidates = <Song>[];
      for (final candidate in groups.expand((e) => e)) {
        final key = '${candidate.line.name}:${candidate.handle}';
        if (!tried.add(key)) continue;
        if (sameRecording(candidate, song)) candidates.add(candidate);
      }
      if (candidates.isEmpty) continue;
      candidates.sort((a, b) {
        int diff(Song s) => song.durationMS > 0 && s.durationMS > 0
            ? (s.durationMS - song.durationMS).abs()
            : 999999;
        return diff(a).compareTo(diff(b));
      });
      try {
        return await _raceFirst([
          for (final candidate in candidates.take(8))
            () => candidate.handle.startsWith('kw:')
                ? _resolveKuwo(candidate.handle.substring(3), quality,
                    durationMS: candidate.durationMS)
                : _nativeResolve(candidate, quality),
        ]);
      } catch (e) {
        last = e;
      }
    }
    throw Exception(last ?? '没有找到同一首歌');
  }

  // ------------------------------ lyrics ---------------------------------

  static Future<LyricsSheet> lyrics(Song song) async {
    try {
      if (song.line == Line.one) return await _wyLyrics(song.handle);
      if (song.line == Line.two) return await _qqLyrics(song.handle);
      // Other lines: same-song lookup on line one, tight match only.
      final found = await _netease('${song.name} ${song.artist}');
      for (final candidate in found) {
        if (candidate.name == song.name &&
            (candidate.durationMS - song.durationMS).abs() <= 5000) {
          return await _wyLyrics(candidate.handle);
        }
      }
    } catch (_) {}
    return const LyricsSheet();
  }

  static Future<LyricsSheet> _wyLyrics(String id) async {
    final url = Uri.parse(
            Api.ep('wyLyricV1', 'https://music.163.com/api/song/lyric/v1'))
        .replace(
      queryParameters: {
        'id': id,
        'cp': 'false',
        'lv': '0',
        'kv': '0',
        'tv': '0',
        'rv': '0',
        'yv': '0',
        'ytv': '0',
        'yrv': '0',
      },
    );
    final json = _m(
      await _json(
        url,
        headers: _wyHeaders,
        timeout: const Duration(seconds: 8),
      ),
    );
    String body(String key) => _s(_m(json[key])['lyric']);
    final sheet = parseLyrics(
      lrc: body('lrc'),
      yrc: body('yrc'),
      translation: body('ytlrc').isNotEmpty ? body('ytlrc') : body('tlyric'),
      romaji: body('yromalrc').isNotEmpty ? body('yromalrc') : body('romalrc'),
    );
    if (!sheet.isEmpty || sheet.isInstrumental) return sheet;
    // The v1 body sometimes comes back empty for older songs; the
    // classic endpoint still carries them.
    final classic =
        Uri.parse(Api.ep('wyLyric', 'https://music.163.com/api/song/lyric'))
            .replace(
      queryParameters: {
        'id': id,
        'lv': '-1',
        'kv': '-1',
        'tv': '-1',
        'rv': '-1',
      },
    );
    final fallback = _m(
      await _json(
        classic,
        headers: _wyHeaders,
        timeout: const Duration(seconds: 8),
      ),
    );
    String oldBody(String key) => _s(_m(fallback[key])['lyric']);
    return parseLyrics(
      lrc: oldBody('lrc'),
      yrc: oldBody('yrc'),
      translation: oldBody('tlyric'),
      romaji: oldBody('romalrc'),
    );
  }

  static Future<LyricsSheet> _qqLyrics(String mid) async {
    final url = Uri.parse(
      Api.ep('txLyric',
          'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg'),
    ).replace(
      queryParameters: {
        'songmid': mid,
        'format': 'json',
        'nobase64': '1',
        'g_tk': '5381',
      },
    );
    final json = _m(
      await _json(
        url,
        headers: _txHeaders,
        timeout: const Duration(seconds: 8),
      ),
    );
    return parseLyrics(
      lrc: _s(json['lyric']),
      yrc: '',
      translation: _readableTranslation(json['trans']),
    );
  }

  /// Translations sometimes arrive base64-wrapped; only a body
  /// that actually carries timestamps counts.
  static String _readableTranslation(dynamic value) {
    final text = _s(value);
    if (text.isEmpty) return '';
    var decoded = text;
    try {
      decoded = utf8.decode(base64Decode(text));
    } catch (_) {
      decoded = text;
    }
    return RegExp(r'\[\d{1,3}:\d{2}').hasMatch(decoded) ? decoded : '';
  }

  static List<LyricLine> parseLrc(String lrc,
          [String translation = '', String romaji = '']) =>
      parseLyrics(lrc: lrc, yrc: '', translation: translation, romaji: romaji)
          .lines;

  /// Builds the lyric sheet from the bodies a service returns.
  /// Word-timed lines win when present; otherwise each line-timed
  /// line gets its time spread across its characters (estimated,
  /// never marked as real word timing). Credit rows (词 / 曲 /
  /// 编曲 …) never enter the sheet.
  static LyricsSheet parseLyrics({
    required String lrc,
    required String yrc,
    required String translation,
    String romaji = '',
  }) {
    var instrumental = false;
    var main = _parseLrcPairs(lrc);

    const instrumentalMarker = '纯音乐，请欣赏';
    if (main.isNotEmpty &&
        main.length <= 10 &&
        main.any((l) => l.$2.contains(instrumentalMarker))) {
      instrumental = true;
      main = main
          .where(
              (l) => !l.$2.contains(instrumentalMarker) && !_isCreditLine(l.$2))
          .toList();
      if (main.isEmpty) {
        return const LyricsSheet(isInstrumental: true);
      }
    }
    main = main.where((l) => l.$2.isNotEmpty && !_isCreditLine(l.$2)).toList();

    var lines = _parseYrc(yrc).where((l) => !_isCreditLine(l.text)).toList();
    if (lines.isEmpty) {
      lines = [
        for (var i = 0; i < main.length; i++)
          () {
            final (time, text) = main[i];
            final next = i + 1 < main.length ? main[i + 1].$1 : double.infinity;
            final end = min(max(next, time), time + 6);
            return LyricLine.timed(
              time: time,
              end: end,
              text: text,
              words: _spreadWords(text, time, end),
            );
          }(),
      ];
    } else {
      // The line body's [offset:] also shifts the word-timed
      // lines: when those are present the line body is dropped
      // and the offset it carried went with it.
      final offset = _lrcOffset(lrc);
      if (offset != 0) {
        lines = [
          for (final line in lines)
            LyricLine.timed(
              time: max(0, line.time - offset),
              end: max(0, line.end - offset),
              text: line.text,
              words: line.words
                  ?.map((w) => LyricWord(w.text, w.start - offset, w.duration))
                  .toList(),
              hasWordTiming: true,
            ),
        ];
      }
    }
    if (lines.isEmpty) return LyricsSheet(isInstrumental: instrumental);

    // Translation pairing: a line and a translation line pair up
    // when each is the other's nearest in time, within 1.5 s, so
    // one translation never serves two lines or lands on a
    // neighbour.
    final secondary = _parseLrcPairs(translation)
        .where((l) => l.$2.isNotEmpty && !_isCreditLine(l.$2))
        .toList();
    if (secondary.isNotEmpty) {
      int? nearest(double time, List<double> times) {
        int? best;
        for (var i = 0; i < times.length; i++) {
          if (best != null &&
              (times[best] - time).abs() <= (times[i] - time).abs()) {
            continue;
          }
          best = i;
        }
        return best;
      }

      final lineTimes = lines.map((l) => l.time).toList();
      final secondaryTimes = secondary.map((l) => l.$1).toList();
      final lineForSecondary = [
        for (final t in secondaryTimes) nearest(t, lineTimes),
      ];
      for (var i = 0; i < lineTimes.length; i++) {
        final match = nearest(lineTimes[i], secondaryTimes);
        if (match == null ||
            lineForSecondary[match] != i ||
            (secondaryTimes[match] - lineTimes[i]).abs() >= 1.5 ||
            secondary[match].$2 == lines[i].text) {
          continue;
        }
        lines[i].translation = secondary[match].$2;
      }
    }

    // Romaji pairs by nearest time within 1.5 s, only when the
    // service actually carries it; nothing is generated locally.
    final roma = _parseLrcPairs(romaji)
        .where((l) => l.$2.isNotEmpty && !_isCreditLine(l.$2))
        .toList();
    if (roma.isNotEmpty) {
      for (final line in lines) {
        (double, String)? hit;
        for (final candidate in roma) {
          if (hit == null ||
              (candidate.$1 - line.time).abs() < (hit.$1 - line.time).abs()) {
            hit = candidate;
          }
        }
        if (hit != null &&
            (hit.$1 - line.time).abs() < 1.5 &&
            hit.$2 != line.text) {
          line.romaji = hit.$2;
        }
      }
    }
    return LyricsSheet(lines: lines, isInstrumental: instrumental);
  }

  static bool _isCreditLine(String text) {
    final t = text.trim();
    const prefixes = [
      '词',
      '曲',
      '编曲',
      '制作人',
      '作词',
      '作曲',
      '演唱',
      '歌手',
      '专辑',
      '混音',
      '母带',
      '和声',
      '录音',
      '吉他',
      '贝斯',
      '鼓',
      '键盘',
      '弦乐',
      '发行',
      '出品',
      'OP',
      'SP',
    ];
    return prefixes.any(
      (p) => t.startsWith('$p：') || t.startsWith('$p:') || t.startsWith('$p '),
    );
  }

  /// The LRC body's global `[offset:]` tag in seconds. A positive
  /// offset shows the lyrics sooner, so it is subtracted.
  static double _lrcOffset(String lrc) {
    var offset = 0.0;
    for (final raw in lrc.split('\n')) {
      final line = raw.trim();
      if (!line.startsWith('[offset:') && !line.startsWith('[offset :')) {
        continue;
      }
      final inner =
          line.substring('[offset'.length).replaceAll(RegExp(r'[ :\[\]]'), '');
      final ms = double.tryParse(inner);
      if (ms != null && ms.isFinite && ms.abs() <= 3600000) {
        offset = ms / 1000;
      }
    }
    return offset;
  }

  /// Parses an LRC body into (time, text) pairs. Handles multiple
  /// timestamps per line and both `.` / `:` millisecond
  /// separators.
  static List<(double, String)> _parseLrcPairs(String lrc) {
    final result = <(double, String)>[];
    final offset = _lrcOffset(lrc);
    for (final raw in lrc.split('\n')) {
      var line = raw.trim();
      if (line.isEmpty) continue;
      final stamps = <double>[];
      while (line.startsWith('[')) {
        final close = line.indexOf(']');
        if (close < 0) break;
        final time = _timestamp(line.substring(1, close));
        if (time == null) break;
        stamps.add(time);
        line = line.substring(close + 1).trim();
      }
      for (final stamp in stamps) {
        final time = stamp - offset;
        // A timestamp past an hour is a corrupt tag, not a lyric
        // line; it would poison the cursor ordering.
        if (!time.isFinite || time > 3600) continue;
        result.add((max(0, time), line));
      }
    }
    result.sort((a, b) => a.$1.compareTo(b.$1));
    return result;
  }

  static double? _timestamp(String stamp) {
    final parts = stamp.split(':');
    if (parts.length != 2) return null;
    final minutes = double.tryParse(parts[0]);
    if (minutes == null) return null;
    final secondParts = parts[1].split(RegExp(r'[.:]'));
    final seconds = double.tryParse(secondParts.first);
    if (seconds == null) return null;
    var fraction = 0.0;
    if (secondParts.length > 1) {
      final ms = double.tryParse(secondParts[1]);
      if (ms != null) fraction = ms / pow(10, secondParts[1].length);
    }
    final time = minutes * 60 + seconds + fraction;
    return time.isFinite ? time : null;
  }

  /// Parses word-timed lyrics: each content line is
  /// `[lineStartMs,lineDurMs](wStartMs,wDurMs,0)word…`. JSON
  /// metadata (credits) lines do not match the `[num,num]` head
  /// and are skipped. A blank token rides on the word before it,
  /// so the words' text joined is the line's text.
  static List<LyricLine> _parseYrc(String yrc) {
    final lines = <LyricLine>[];
    final wordTag = RegExp(r'^\((\d+(?:\.\d+)?),(\d+(?:\.\d+)?)(?:,[^)]*)?\)');
    for (final raw in yrc.split('\n')) {
      final line = raw.trim();
      if (!line.startsWith('[')) continue;
      final close = line.indexOf(']');
      if (close < 0) continue;
      final head = line.substring(1, close).split(',');
      if (head.length != 2) continue;
      final startMs = double.tryParse(head[0]);
      final durationMs = double.tryParse(head[1]);
      if (startMs == null || durationMs == null) continue;
      final lineStart = startMs / 1000;
      final lineDuration = durationMs / 1000;
      if (!lineStart.isFinite || lineStart > 3600) continue;

      var rest = line.substring(close + 1);
      final words = <LyricWord>[];
      while (rest.startsWith('(')) {
        final tag = wordTag.firstMatch(rest);
        if (tag == null) break;
        final wordStartMs = double.parse(tag.group(1)!);
        final wordDurationMs = double.parse(tag.group(2)!);
        rest = rest.substring(tag.end);
        // The word text runs up to the next word tag.
        var textEnd = rest.length;
        for (var i = 0; i < rest.length; i++) {
          if (rest[i] == '(' && wordTag.hasMatch(rest.substring(i))) {
            textEnd = i;
            break;
          }
        }
        final piece = rest.substring(0, textEnd);
        rest = rest.substring(textEnd);
        final start = wordStartMs / 1000;
        final duration = wordDurationMs / 1000;
        if (!start.isFinite || start > 3600) continue;
        if (piece.trim().isEmpty) {
          if (words.isNotEmpty) words.last.text += piece;
          continue;
        }
        words.add(LyricWord(
          piece,
          start,
          duration.isFinite ? duration.clamp(0, 3600).toDouble() : 0,
        ));
      }
      if (words.isNotEmpty) {
        words.first.text = words.first.text.trimLeft();
        words.last.text = words.last.text.trimRight();
      }
      words.removeWhere((w) => w.text.isEmpty);
      words.sort((a, b) => a.start.compareTo(b.start));
      final text = words.map((w) => w.text).join();
      if (text.isEmpty) continue;
      final rawEnd = lineDuration > 0 && lineDuration.isFinite
          ? lineStart + min(lineDuration, 3600)
          : (words.isEmpty ? lineStart : words.last.end);
      lines.add(LyricLine.timed(
        time: max(0, lineStart),
        end: max(0, rawEnd.isFinite ? rawEnd : lineStart),
        text: text,
        words: words,
        hasWordTiming: true,
      ));
    }
    lines.sort((a, b) => a.time.compareTo(b.time));
    return lines;
  }

  /// Spreads a line's time across its characters for a song
  /// without word timing of its own: each CJK character is a word
  /// of its own, anything else splits on whitespace, and 85 % of
  /// the line is shared out by letter count. Estimated timing
  /// only; [LyricLine.hasWordTiming] stays false.
  static List<LyricWord>? _spreadWords(String text, double start, double end) {
    final units = <String>[];
    var current = '';
    void flush() {
      if (current.isEmpty) return;
      units.add(current);
      current = '';
    }

    for (final rune in text.runes) {
      final character = String.fromCharCode(rune);
      if (character.trim().isEmpty) {
        if (current.isEmpty && units.isNotEmpty) {
          units[units.length - 1] += character;
        } else {
          current += character;
          if (current.trim().isNotEmpty) flush();
        }
      } else if (_isCjk(rune)) {
        flush();
        units.add(character);
      } else {
        current += character;
      }
    }
    flush();
    final weights = units
        .map((u) => u.runes.where((r) => _isLetterOrDigit(r)).length)
        .toList();
    final total = weights.fold(0, (a, b) => a + b);
    if (total == 0 || end <= start) return null;
    final span = (end - start) * 0.85;
    var at = start;
    final words = <LyricWord>[];
    for (var i = 0; i < units.length; i++) {
      final duration = span * weights[i] / total;
      words.add(LyricWord(units[i], at, duration));
      at += duration;
    }
    return words;
  }

  static bool _isCjk(int rune) =>
      (rune >= 0x1100 && rune <= 0x11FF) ||
      (rune >= 0x2E80 && rune <= 0x9FFF) ||
      (rune >= 0xAC00 && rune <= 0xD7AF) ||
      (rune >= 0xF900 && rune <= 0xFAFF) ||
      (rune >= 0x20000 && rune <= 0x2FA1F);

  static bool _isLetterOrDigit(int rune) =>
      (rune >= 0x30 && rune <= 0x39) ||
      (rune >= 0x41 && rune <= 0x5A) ||
      (rune >= 0x61 && rune <= 0x7A) ||
      rune > 0x7F;

  // --------------------------- playlist import ----------------------------

  static Future<Playlist> importPlaylist(String text) async {
    final trimmed = text.trim();
    final idMatch = RegExp(r'(?<![A-Za-z])id=(\d+)').firstMatch(trimmed) ??
        RegExp(r'playlist/(\d+)').firstMatch(trimmed);
    if (trimmed.contains('music.163.com') && idMatch != null) {
      final url = Uri.parse(
        Api.ep('wyPlaylist', 'https://music.163.com/api/v6/playlist/detail'),
      ).replace(queryParameters: {'id': idMatch.group(1)!});
      final json = _m(
        await _json(
          url,
          headers: _wyHeaders,
          timeout: const Duration(seconds: 8),
        ),
      );
      final playlist = _m(json['playlist']);
      final songs = _l(playlist['tracks'])
          .map((raw) {
            final item = _m(raw);
            final album = _m(item['al']);
            final pic = _s(album['picUrl']);
            return Song(
              name: _s(item['name']),
              artist: _l(item['ar']).map((a) => _s(_m(a)['name'])).join(' / '),
              album: _s(album['name']),
              cover: pic.isEmpty ? null : pic,
              durationMS: _i(item['dt']),
              line: Line.one,
              handle: _s(item['id']),
            );
          })
          .where((s) => s.handle.isNotEmpty)
          .toList();
      return Playlist(
        id: '${DateTime.now().millisecondsSinceEpoch}',
        name: _s(playlist['name']).isEmpty ? '导入歌单' : _s(playlist['name']),
        songs: songs,
      );
    }
    throw Exception('没找到歌单 ID，换个链接试试');
  }
}

// ------------------------------- store -------------------------------------

/// The equalizer effect only exists on Android; on Windows the
/// gains can be saved but never take effect, and the UI says so
/// instead of pretending the switch works.
bool get sodaEqSupported => Platform.isAndroid;

/// Dialog text controllers must outlive the dialog's exit
/// animation; disposing the moment showDialog returns rebuilds
/// the closing TextField with a dead controller.
void sodaDisposeLater(TextEditingController controller) {
  Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
}

class Store extends ChangeNotifier {
  List<Song> liked = [];
  List<Song> recent = [];
  List<Playlist> playlists = [];

  /// Favourited artists / albums / playlists (Soda 6.0 detail
  /// pages). Kept as catalog references, newest first; opening
  /// one re-reads its songs, so a favourite never goes stale.
  List<ArtistItem> favoriteArtists = [];
  List<AlbumItem> favoriteAlbums = [];
  List<PlaylistItem> favoritePlaylists = [];
  List<String> searchHistory = [];
  Quality quality = Quality.master;

  /// A preset id or 'custom'. A fresh install uses 奶油汽水
  /// following the system; an existing save keeps its theme.
  String themeId = 'cream';

  /// 'system', 'light' or 'dark': which palette of the picked
  /// theme is live.
  String appearance = sodaSystemThemeId;
  Color customAccent = sodaRed;
  Color customBackground = const Color(0xFFF6F5F1);

  /// Fed by the app root so the system theme can pick the cream
  /// or vinyl palette as the device scheme changes.
  Brightness systemBrightness = Brightness.light;
  bool showTranslation = true;
  bool showRomaji = false;
  double lyricScale = 1.0;
  PlayerStyle style = PlayerStyle.classic;
  bool offline = false;
  Quality downloadQuality = Quality.lossless;
  String eqPreset = '原声';
  List<double> eqGains = List.filled(5, 0.0);
  bool eqEnabled = true;
  bool smartAudio = true;
  bool loudnessNormalize = true;

  /// AutoMix crossfade between tracks; off unless turned on.
  bool autoMix = false;
  Map<String, int> playCounts = {};
  Map<String, Song> playedSongs = {};
  List<Song> downloads = [];
  bool onboarded = false;
  String lineConfigVersion = '内置';
  String lineConfigDismissedVersion = '';

  /// When the user last exported a backup (epoch ms, 0 = never).
  /// Drives the monthly backup reminder.
  int lastBackupExportMs = 0;
  List<String> diagnostics = [];
  String? saveError;

  static const _key = 'soda.library.v1';
  static const _backupKey = 'soda.library.v1.backup';
  static const _corruptKey = 'soda.library.v1.corrupt';
  static const _dataVersion = 2;

  /// Top-level fields this build does not know (written by a
  /// newer build) are carried through untouched, so opening an
  /// older build never strips a newer build's data.
  Map<String, dynamic> _unknownFields = {};
  static const _knownFields = {
    'version',
    'liked',
    'recent',
    'playlists',
    'favoriteArtists',
    'favoriteAlbums',
    'favoritePlaylists',
    'history',
    'quality',
    'theme',
    'themeId',
    'appearance',
    'customAccent',
    'customBackground',
    'translation',
    'romaji',
    'lyricScale',
    'style',
    'offline',
    'downloadQuality',
    'eqPreset',
    'eqGains',
    'eqEnabled',
    'smartAudio',
    'loudnessNormalize',
    'autoMix',
    'playCounts',
    'playedSongs',
    'downloads',
    'onboarded',
    'lineConfigVersion',
    'lineConfigDismissedVersion',
    'lastBackupExportMs',
    'diagnostics',
  };

  SodaThemeSpec get customSpec => sodaCustomSpec(customAccent, customBackground,
      darkMode: appearance == sodaSystemThemeId ? null : effectiveDark);

  bool get effectiveDark => switch (appearance) {
        'dark' => true,
        'light' => false,
        _ => systemBrightness == Brightness.dark,
      };

  SodaThemeSpec get themeSpec => themeId == sodaCustomThemeId
      ? customSpec
      : sodaThemeById(themeId, dark: effectiveDark);

  void setTheme(String id) {
    themeId = id;
    save();
  }

  void setAppearance(String value) {
    appearance = value;
    save();
  }

  void setSystemBrightness(Brightness brightness) {
    if (systemBrightness == brightness) return;
    systemBrightness = brightness;
    if (appearance == sodaSystemThemeId) notifyListeners();
  }

  /// Live-applies custom colours; slider drags pass persist:false and
  /// save once on release.
  void setCustomColors(Color accent, Color background, {bool persist = true}) {
    customAccent = accent;
    customBackground = background;
    themeId = sodaCustomThemeId;
    if (persist) {
      save();
    } else {
      notifyListeners();
    }
  }

  /// Loads the library. A damaged main copy falls back to the
  /// backup copy; damaged bytes are quarantined under their own
  /// key instead of being overwritten, and each section is
  /// validated on its own so one bad section never takes the
  /// rest of the library down with it.
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) {
      final backup = prefs.getString(_backupKey);
      final restored = backup == null ? null : _tryParse(backup);
      if (restored != null) {
        _apply(restored);
        saveError = '资料库已从备份恢复';
      } else if (backup != null) {
        await _quarantine(prefs, backup, suffix: 'backup');
      }
    }
    if (raw != null) {
      final parsed = _tryParse(raw);
      if (parsed != null) {
        _apply(parsed);
      } else {
        await _quarantine(prefs, raw);
        final backup = prefs.getString(_backupKey);
        final restored = backup == null ? null : _tryParse(backup);
        if (restored != null) {
          _apply(restored);
          saveError = '资料库已从备份恢复';
        } else {
          if (backup != null) {
            await _quarantine(prefs, backup, suffix: 'backup');
          }
          saveError = '资料库损坏，已保留原数据并从空白开始';
        }
      }
    }
    await _repairDownloads();
    notifyListeners();
  }

  /// Older builds named download files by title and artist only,
  /// so two different songs could share one file and deleting
  /// either removed the other's audio. Give every record its own
  /// file (duplicating the shared one) and drop duplicate records for
  /// the same song, preferring a record whose file still exists.
  Future<void> _repairDownloads() async {
    var changed = false;
    final byId = <String, Song>{};
    for (final song in downloads) {
      final kept = byId[song.id];
      if (kept == null) {
        byId[song.id] = song;
      } else {
        changed = true;
        final keptPath = kept.localPath;
        final songPath = song.localPath;
        final keptOk = keptPath != null && File(keptPath).existsSync();
        final songOk = songPath != null && File(songPath).existsSync();
        if (!keptOk && songOk) byId[song.id] = song;
      }
    }
    if (changed) downloads = byId.values.toList();

    final seenPaths = <String>{};
    for (final song in downloads) {
      final path = song.localPath;
      if (path == null || seenPaths.add(path)) continue;
      final source = File(path);
      if (!await source.exists()) continue;
      final dot = path.lastIndexOf('.');
      final slash = path.lastIndexOf(RegExp(r'[/\\]'));
      final stem = dot > slash ? path.substring(0, dot) : path;
      final ext = dot > slash ? path.substring(dot) : '';
      var dest = File('$stem-${_stableHash(song.id)}$ext');
      var suffix = 1;
      while (await dest.exists() || seenPaths.contains(dest.path)) {
        suffix++;
        dest = File('$stem-${_stableHash(song.id)}-$suffix$ext');
      }
      try {
        await source.copy(dest.path);
        song.localPath = dest.path;
        seenPaths.add(dest.path);
        changed = true;
      } catch (_) {
        // Keep the shared record rather than lose the song; a
        // later delete still checks for sharing before removing.
      }
    }
    if (changed) await save();
  }

  /// Removes a download record and its file. A file still
  /// referenced by another record is left in place, so deleting
  /// one song can never take another song's audio with it.
  /// Returns false (keeping the record) when a file that should
  /// be removed cannot be deleted.
  Future<bool> deleteDownload(Song song) async {
    final removed = downloads.where((s) => s.id == song.id).toList();
    if (removed.isEmpty) return true;
    final remainingPaths = downloads
        .where((s) => s.id != song.id)
        .map((s) => s.localPath)
        .whereType<String>()
        .toSet();
    final paths = removed
        .map((s) => s.localPath)
        .whereType<String>()
        .where((path) => !remainingPaths.contains(path))
        .toSet();
    for (final path in paths) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        return false;
      }
    }
    downloads.removeWhere((s) => s.id == song.id);
    await save();
    return true;
  }

  Map<String, dynamic>? _tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> _quarantine(SharedPreferences prefs, String raw,
      {String suffix = 'main'}) async {
    try {
      final key = suffix == 'main' ? _corruptKey : '$_corruptKey.$suffix';
      if (prefs.getString(key) != raw) {
        await prefs.setString(key, raw);
      }
    } catch (_) {
      // Quarantine is best-effort; startup must not block on it.
    }
  }

  void _apply(Map<String, dynamic> j) {
    _unknownFields = {
      for (final entry in j.entries)
        if (!_knownFields.contains(entry.key)) entry.key: entry.value,
    };
    liked = _songs(j['liked']);
    recent = _songs(j['recent']);
    playlists = _playlists(j['playlists']);
    favoriteArtists = _catalog(j['favoriteArtists'], ArtistItem.fromJson,
        (a) => a.id.isNotEmpty && a.name.isNotEmpty);
    favoriteAlbums = _catalog(j['favoriteAlbums'], AlbumItem.fromJson,
        (a) => a.id.isNotEmpty && a.name.isNotEmpty);
    favoritePlaylists = _catalog(j['favoritePlaylists'], PlaylistItem.fromJson,
        (a) => a.id.isNotEmpty && a.name.isNotEmpty);
    searchHistory = _strings(j['history']);
    quality = _quality(j['quality'], Quality.master);
    // Themes carry their own brightness. Older saves only had a
    // light/dark choice: map dark to 午夜黑胶, anything else to
    // 奶油汽水. The old cover-wash value is dropped.
    final savedTheme = j['themeId'];
    final savedAppearance = j['appearance'];
    if (savedTheme == sodaSystemThemeId || savedTheme == null) {
      // Fresh install, or the old follow-system entry: cream
      // theme, scheme follows the device.
      if (savedTheme == null && j['theme'] == 'dark') {
        themeId = 'vinyl';
        appearance = 'dark';
      } else if (savedTheme == null && j['theme'] == 'light') {
        themeId = 'cream';
        appearance = 'light';
      } else {
        themeId = 'cream';
        appearance = sodaSystemThemeId;
      }
    } else if (savedTheme is String && savedTheme.isNotEmpty) {
      themeId = savedTheme;
      if (savedAppearance is String &&
          const {sodaSystemThemeId, 'light', 'dark'}
              .contains(savedAppearance)) {
        appearance = savedAppearance;
      } else if (savedTheme == sodaCustomThemeId) {
        appearance = sodaSystemThemeId;
      } else {
        // A theme picked before themes had both schemes fixed
        // the scheme to its own nature; keep exactly that
        // until the user changes the appearance choice.
        appearance = const {'vinyl', 'amber', 'deep-sea', 'graphite-gold'}
                .contains(savedTheme)
            ? 'dark'
            : 'light';
      }
    } else {
      themeId = 'cream';
      appearance = sodaSystemThemeId;
    }
    customAccent = _color(j['customAccent'], sodaRed);
    customBackground = _color(j['customBackground'], const Color(0xFFF6F5F1));
    showTranslation =
        j['translation'] is bool ? j['translation'] as bool : true;
    showRomaji = j['romaji'] is bool ? j['romaji'] as bool : false;
    final scale = j['lyricScale'];
    lyricScale =
        scale is num && scale.isFinite ? scale.toDouble().clamp(0.8, 1.6) : 1.0;
    style = PlayerStyle.values.firstWhere((e) => e.name == j['style'],
        orElse: () => PlayerStyle.classic);
    offline = j['offline'] is bool ? j['offline'] as bool : false;
    downloadQuality = _quality(j['downloadQuality'], Quality.lossless);
    eqPreset = j['eqPreset'] is String ? j['eqPreset'] as String : '原声';
    eqGains = _eqGains(j['eqGains']);
    eqEnabled = j['eqEnabled'] is bool ? j['eqEnabled'] as bool : true;
    smartAudio = j['smartAudio'] is bool ? j['smartAudio'] as bool : true;
    loudnessNormalize =
        j['loudnessNormalize'] is bool ? j['loudnessNormalize'] as bool : true;
    autoMix = j['autoMix'] is bool ? j['autoMix'] as bool : false;
    playCounts = _playCounts(j['playCounts']);
    playedSongs = _playedSongs(j['playedSongs']);
    downloads = _songs(j['downloads']);
    onboarded = j['onboarded'] is bool ? j['onboarded'] as bool : false;
    lineConfigVersion = j['lineConfigVersion'] is String
        ? j['lineConfigVersion'] as String
        : '内置';
    lineConfigDismissedVersion = j['lineConfigDismissedVersion'] is String
        ? j['lineConfigDismissedVersion'] as String
        : '';
    final lastBackup = j['lastBackupExportMs'];
    lastBackupExportMs =
        lastBackup is num && lastBackup.isFinite && lastBackup > 0
            ? lastBackup.toInt()
            : 0;
    diagnostics = _strings(j['diagnostics']);
  }

  /// A month without an exported backup while there is
  /// something to lose: remind once at launch (Soda 5.0).
  bool backupDue({DateTime? now}) {
    if (liked.isEmpty && playlists.isEmpty) return false;
    if (lastBackupExportMs <= 0) return true;
    final at = now ?? DateTime.now();
    return at.millisecondsSinceEpoch - lastBackupExportMs >
        30 * 24 * 3600 * 1000;
  }

  void markBackupExported({DateTime? now}) {
    lastBackupExportMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    save();
  }

  Quality _quality(dynamic v, Quality fallback) =>
      Quality.values.firstWhere((e) => e.name == v, orElse: () => fallback);

  Color _color(dynamic v, Color fallback) =>
      v is num && v.isFinite ? Color(v.toInt()) : fallback;

  List<String> _strings(dynamic v) =>
      v is List ? v.whereType<String>().toList() : [];

  List<Song> _songs(dynamic v) {
    if (v is! List) return [];
    final out = <Song>[];
    for (final entry in v) {
      if (entry is! Map) continue;
      try {
        final song = Song.fromJson(Map<String, dynamic>.from(entry));
        if (song.name.isNotEmpty || song.handle.isNotEmpty) out.add(song);
      } catch (_) {
        // Skip the one damaged entry, keep the rest.
      }
    }
    return out;
  }

  List<Playlist> _playlists(dynamic v) {
    if (v is! List) return [];
    final out = <Playlist>[];
    for (final entry in v) {
      if (entry is! Map) continue;
      try {
        final map = Map<String, dynamic>.from(entry);
        out.add(Playlist(
          id: map['id'] is String ? map['id'] as String : '',
          name: map['name'] is String ? map['name'] as String : '',
          songs: _songs(map['songs']),
        ));
      } catch (_) {
        // Skip the one damaged playlist, keep the rest.
      }
    }
    return out;
  }

  List<T> _catalog<T>(dynamic v, T Function(Map<String, dynamic>) parse,
      bool Function(T) valid) {
    if (v is! List) return [];
    final out = <T>[];
    for (final entry in v) {
      if (entry is! Map) continue;
      try {
        final item = parse(Map<String, dynamic>.from(entry));
        if (valid(item)) out.add(item);
      } catch (_) {
        // Skip the one damaged entry, keep the rest.
      }
    }
    return out;
  }

  List<double> _eqGains(dynamic v) {
    if (v is! List || v.length != 5) return List.filled(5, 0.0);
    final gains = <double>[];
    for (final entry in v) {
      if (entry is! num || !entry.isFinite) return List.filled(5, 0.0);
      gains.add(entry.toDouble());
    }
    return gains;
  }

  Map<String, int> _playCounts(dynamic v) {
    if (v is! Map) return {};
    final out = <String, int>{};
    for (final entry in v.entries) {
      final count = entry.value;
      if (count is num && count.isFinite && count >= 0) {
        out['${entry.key}'] = count.toInt();
      }
    }
    return out;
  }

  Map<String, Song> _playedSongs(dynamic v) {
    if (v is! Map) return {};
    final out = <String, Song>{};
    for (final entry in v.entries) {
      if (entry.value is! Map) continue;
      try {
        out['${entry.key}'] =
            Song.fromJson(Map<String, dynamic>.from(entry.value as Map));
      } catch (_) {
        // Skip the one damaged entry, keep the rest.
      }
    }
    return out;
  }

  Map<String, dynamic> _snapshot() => {
        ..._unknownFields,
        'version': _dataVersion,
        'liked': liked.map((s) => s.toJson()).toList(),
        'recent': recent.map((s) => s.toJson()).toList(),
        'playlists': playlists.map((p) => p.toJson()).toList(),
        'favoriteArtists': favoriteArtists.map((a) => a.toJson()).toList(),
        'favoriteAlbums': favoriteAlbums.map((a) => a.toJson()).toList(),
        'favoritePlaylists': favoritePlaylists.map((a) => a.toJson()).toList(),
        'history': searchHistory,
        'quality': quality.name,
        // Kept so an older build still opens in the right brightness.
        'theme': themeSpec.dark ? 'dark' : 'light',
        'themeId': themeId,
        'appearance': appearance,
        'customAccent': customAccent.toARGB32(),
        'customBackground': customBackground.toARGB32(),
        'translation': showTranslation,
        'romaji': showRomaji,
        'lyricScale': lyricScale,
        'style': style.name,
        'offline': offline,
        'downloadQuality': downloadQuality.name,
        'eqPreset': eqPreset,
        'eqGains': eqGains,
        'eqEnabled': eqEnabled,
        'smartAudio': smartAudio,
        'loudnessNormalize': loudnessNormalize,
        'autoMix': autoMix,
        'playCounts': playCounts,
        'playedSongs': playedSongs.map((k, v) => MapEntry(k, v.toJson())),
        'downloads': downloads.map((s) => s.toJson()).toList(),
        'onboarded': onboarded,
        'lineConfigVersion': lineConfigVersion,
        'lineConfigDismissedVersion': lineConfigDismissedVersion,
        'lastBackupExportMs': lastBackupExportMs,
        'diagnostics': diagnostics,
      };

  Future<void> _saveChain = Future.value();

  /// Saves are serialised: each call snapshots synchronously and
  /// writes in call order, so a slow earlier write can never land
  /// after a newer one. The previous good copy becomes the
  /// backup before the main copy is replaced.
  Future<void> save() {
    final snapshot = _snapshot();
    final run = _saveChain.then((_) => _writeSnapshot(snapshot));
    _saveChain = run.catchError((_) {});
    return run;
  }

  Future<void> _writeSnapshot(Map<String, dynamic> snapshot) async {
    try {
      // Validate before touching storage: the bytes must decode
      // back to the same shape.
      final encoded = jsonEncode(snapshot);
      if (_tryParse(encoded) == null) {
        throw const FormatException('snapshot did not round-trip');
      }
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getString(_key);
      if (current != null && current != encoded && _tryParse(current) != null) {
        await prefs.setString(_backupKey, current);
      }
      final ok = await prefs.setString(_key, encoded);
      if (!ok) throw Exception('storage refused the write');
      saveError = null;
    } catch (e) {
      saveError = '资料库保存失败，请检查存储空间';
    }
    notifyListeners();
  }

  bool isLiked(Song song) => liked.any((s) => s.id == song.id);

  void toggleLiked(Song song) {
    final wasLiked = isLiked(song);
    if (wasLiked) {
      liked.removeWhere((s) => s.id == song.id);
    } else {
      liked.insert(0, song);
    }
    Soda30Data.instance.recordEvent(
        wasLiked ? SodaEventType.unliked : SodaEventType.liked, song,
        source: 'toggle');
    notifyListeners();
    save();
  }

  bool isFavoriteArtist(ArtistItem artist) =>
      favoriteArtists.any((a) => a.id == artist.id && a.line == artist.line);

  /// Returns true when the artist is a favourite after the tap.
  bool toggleFavoriteArtist(ArtistItem artist) {
    final was = isFavoriteArtist(artist);
    if (was) {
      favoriteArtists
          .removeWhere((a) => a.id == artist.id && a.line == artist.line);
    } else {
      favoriteArtists.insert(0, artist);
    }
    Soda30Data.instance.recordEvent(
        was
            ? SodaEventType.artistUnfollowed
            : SodaEventType.artistFollowed,
        null,
        source: artist.name);
    notifyListeners();
    save();
    return !was;
  }

  bool isFavoriteAlbum(AlbumItem album) =>
      favoriteAlbums.any((a) => a.id == album.id && a.line == album.line);

  bool toggleFavoriteAlbum(AlbumItem album) {
    final was = isFavoriteAlbum(album);
    if (was) {
      favoriteAlbums
          .removeWhere((a) => a.id == album.id && a.line == album.line);
    } else {
      favoriteAlbums.insert(0, album);
    }
    notifyListeners();
    save();
    return !was;
  }

  bool isFavoritePlaylist(PlaylistItem item) =>
      favoritePlaylists.any((a) => a.id == item.id && a.line == item.line);

  bool toggleFavoritePlaylist(PlaylistItem item) {
    final was = isFavoritePlaylist(item);
    if (was) {
      favoritePlaylists
          .removeWhere((a) => a.id == item.id && a.line == item.line);
    } else {
      favoritePlaylists.insert(0, item);
    }
    notifyListeners();
    save();
    return !was;
  }

  void recordPlay(Song song, {String context = 'player'}) {
    playCounts[song.id] = (playCounts[song.id] ?? 0) + 1;
    playedSongs[song.id] = song;
    // Timed record for memories / trends / DNA / profile,
    // carrying the playback context it started from.
    Soda30Data.instance.recordPlayEvent(song, source: context);
    addRecent(song);
  }

  void logDiagnostic(String message) {
    diagnostics.insert(0, '${DateTime.now()} $message');
    if (diagnostics.length > 50) diagnostics = diagnostics.sublist(0, 50);
    save();
  }

  void addRecent(Song song) {
    recent.removeWhere((s) => s.id == song.id);
    recent.insert(0, song);
    if (recent.length > 100) recent = recent.sublist(0, 100);
    save();
  }

  void addHistory(String keyword) {
    searchHistory.remove(keyword);
    searchHistory.insert(0, keyword);
    if (searchHistory.length > 20) {
      searchHistory = searchHistory.sublist(0, 20);
    }
    save();
  }
}

/// Stable short hash of a song identity, used to keep download
/// file names unique per song even when two songs share a title
/// and artist. Two FNV-1a passes keep collisions negligible.
String _stableHash(String input) {
  String pass(int seed) {
    var hash = seed;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  return '${pass(0x811c9dc5)}${pass(0x01000193)}';
}

/// In-progress downloads live beside their final file under this
/// marker, so a leftover from a killed process is recognisable
/// (and only ever our own leftovers are cleaned up).
bool _isDownloadTempName(String name) =>
    name.startsWith('.soda-') && name.contains('.part-');

// ------------------------------- player ------------------------------------

enum RepeatMode { off, all, one }

bool _looksLikeAudio(File file) {
  try {
    final raf = file.openSync();
    final head = raf.readSync(16);
    raf.closeSync();
    if (head.isEmpty) return false;
    final s = String.fromCharCodes(head.take(4));
    if (s.startsWith('<') || s.startsWith('{')) return false;
    return true;
  } catch (_) {
    return false;
  }
}

class PlayerCtl extends ChangeNotifier {
  PlayerCtl(this.store) {
    _equalizer = AndroidEqualizer();
    _player = AudioPlayer(
      audioPipeline: AudioPipeline(androidAudioEffects: [_equalizer]),
    );
    _subscriptions.add(_player.positionStream.listen((p) {
      position = p;
      // The stream ticks far faster than any surface redraws;
      // coalesce listener rebuilds to about ten a second. The
      // position field itself is always current, and seeks land
      // far outside the window so they redraw at once.
      final now = DateTime.now();
      if (now.difference(_lastPositionNotify) >=
          const Duration(milliseconds: 100)) {
        _lastPositionNotify = now;
        _positionTrail?.cancel();
        _notify();
      } else {
        _positionTrail?.cancel();
        _positionTrail = Timer(const Duration(milliseconds: 110), _notify);
      }
    }, onError: (_) {}));
    _subscriptions.add(_player.playbackEventStream
        .listen((_) {}, onError: (Object e) => _onStreamError(e)));
    _subscriptions.add(_player.durationStream.listen((d) {
      if (d != null) {
        duration = d;
        _notify();
      }
    }));
    _subscriptions.add(_player.playerStateStream.listen((state) {
      playing = state.playing;
      buffering = state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering;
      if (state.processingState == ProcessingState.completed) _onCompleted();
      _notify();
    }));
    _subscriptions.add(_player.bufferedPositionStream.listen((p) {
      _bufferedPosition = p;
    }));
    applyEq();
  }

  final Store store;
  late final AudioPlayer _player;
  late final AndroidEqualizer _equalizer;
  List<Song> queue = [];
  int index = -1;
  bool playing = false;
  bool buffering = false;
  bool shuffle = false;
  RepeatMode repeat = RepeatMode.all;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  List<LyricLine> lyricLines = [];
  String? error;
  double volume = 1.0;
  double speed = 1.0;
  Timer? _sleepTimer;
  DateTime? sleepEndsAt;
  bool sleepAfterSong = false;
  double downloadProgress = -1;
  int _generation = 0;
  int _recordedTicket = -1;
  int _completedTicket = -1;
  bool _disposed = false;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final Map<String, Future<String?>> _downloadsInFlight = {};
  static int _tempCounter = 0;
  static final Set<String> _activeTempPaths = {};
  DateTime _lastPositionNotify = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _positionTrail;
  bool _startedSounding = false;
  final List<int> _history = [];
  bool lyricsInstrumental = false;

  /// True while this song's lyrics are still being fetched, so
  /// the lyrics surface shows loading instead of 暂无歌词.
  bool lyricsLoading = false;
  bool _wantsPlay = false;
  bool _recovering = false;
  int _recoveryAttempts = 0;
  Duration _lastAdvancePosition = Duration.zero;
  DateTime _lastAdvanceAt = DateTime.now();
  Duration _bufferedPosition = Duration.zero;
  Timer? _stallTimer;
  String? _prefetchedID;
  String? _prefetchedAddress;
  Quality? _prefetchedQuality;
  Quality? _prefetchedActualQuality;
  Quality activeQuality = Quality.master;

  /// True while the sounding file is local; its badge says
  /// 本地文件 instead of borrowing the picked stream tier.
  bool playingLocal = false;
  String get actualQualityLabel =>
      playingLocal ? '本地文件' : activeQuality.label;

  /// Where the current queue came from (search / roam / radio /
  /// mood / discovery / library / detail ...). Recorded with
  /// every track_started event and restored with the queue.
  String playContext = 'queue';
  int _autoMixFiredTicket = -1;

  double get _effectiveVolume {
    final song = current;
    if (!store.loudnessNormalize || song == null) return volume;
    return (volume * SmartAudioEngine.loudnessGain(song.line)).clamp(0.0, 1.0);
  }

  /// Test seams: stand in for address resolution, the platform
  /// player stages and the downloads folder.
  @visibleForTesting
  static Future<String> Function(Song song, Quality quality)? debugResolve;
  @visibleForTesting
  static Future<void> Function(String stage, Song song)? debugPlayerStage;
  @visibleForTesting
  static Directory? debugDownloadsDirectory;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static const _stateKey = 'soda.playerState.v1';
  Future<void> saveState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _stateKey,
          jsonEncode({
            'queue': queue.map((s) => s.toJson()).toList(),
            'index': index,
            'positionMS': position.inMilliseconds,
            'volume': volume,
            'speed': speed,
            'shuffle': shuffle,
            'repeat': repeat.name,
            'playContext': playContext,
          }));
    } catch (_) {}
  }

  Future<void> restoreState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_stateKey);
      if (raw == null) return;
      final j = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      queue = ((j['queue'] as List?) ?? [])
          .map((e) => Song.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      index = (j['index'] as num?)?.toInt() ?? -1;
      if (index >= queue.length) index = queue.isEmpty ? -1 : 0;
      position =
          Duration(milliseconds: (j['positionMS'] as num?)?.toInt() ?? 0);
      volume = ((j['volume'] as num?)?.toDouble() ?? 1).clamp(0.0, 1.0);
      speed = (j['speed'] as num?)?.toDouble() ?? 1;
      shuffle = j['shuffle'] == true;
      repeat = RepeatMode.values.firstWhere((r) => r.name == j['repeat'],
          orElse: () => RepeatMode.all);
      playContext =
          j['playContext'] is String ? j['playContext'] as String : 'queue';
      if (current != null) {
        duration = Duration(milliseconds: current!.durationMS);
      }
      _notify();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _sleepTimer?.cancel();
    _stallTimer?.cancel();
    _positionTrail?.cancel();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    unawaited(_player.dispose().catchError((_) {}));
    super.dispose();
  }

  Song? get current =>
      (index >= 0 && index < queue.length) ? queue[index] : null;

  Future<void> applyEq() async {
    try {
      await _equalizer.setEnabled(store.eqEnabled);
      final params = await _equalizer.parameters;
      final bands = params.bands;
      for (var i = 0; i < bands.length && i < store.eqGains.length; i++) {
        await bands[i].setGain(
            store.eqGains[i].clamp(params.minDecibels, params.maxDecibels));
      }
    } catch (_) {
      // Windows player has no equalizer effect; gains stay saved.
    }
  }

  Future<void> playQueue(List<Song> songs, int start,
      {String source = 'queue'}) async {
    if (songs.isEmpty || start < 0 || start >= songs.length) return;
    queue = List.of(songs);
    playContext = source;
    Soda30Data.instance.recordEvent(SodaEventType.queueChanged, songs[start],
        source: 'replace:$source:${songs.length}');
    saveState();
    await _playAt(start);
  }

  /// Queue switch without replacing what is playing: the songs
  /// go right after the current one (下一首播放).
  void playNext(List<Song> songs, {String source = 'queue'}) {
    if (songs.isEmpty) return;
    if (current == null) {
      playQueue(songs, 0, source: source);
      return;
    }
    final fresh = songs.where((s) => s.id != current!.id).toList();
    queue.insertAll(index + 1, fresh);
    Soda30Data.instance.recordEvent(SodaEventType.queueChanged, current,
        source: 'play-next:$source:${fresh.length}');
    saveState();
    _notify();
  }

  /// Append to the end of the queue, keeping playback untouched.
  void appendQueue(List<Song> songs, {String source = 'queue'}) {
    if (songs.isEmpty) return;
    if (current == null) {
      playQueue(songs, 0, source: source);
      return;
    }
    final known = queue.map((s) => s.id).toSet();
    final fresh = songs.where((s) => !known.contains(s.id)).toList();
    if (fresh.isEmpty) return;
    queue.addAll(fresh);
    Soda30Data.instance.recordEvent(SodaEventType.queueChanged, current,
        source: 'append:$source:${fresh.length}');
    saveState();
    _notify();
  }

  /// Replace the queue without restarting playback (radio
  /// refill / regenerate / dislike): same queueChanged record
  /// as every other queue mutation, listeners told at once.
  void setQueue(List<Song> songs, {required String source, int? index}) {
    queue = List.of(songs);
    if (index != null) this.index = index;
    Soda30Data.instance.recordEvent(
        SodaEventType.queueChanged,
        this.index >= 0 && this.index < queue.length
            ? queue[this.index]
            : null,
        source: '$source:${songs.length}');
    saveState();
    _notify();
  }

  void _onStreamError(Object e) {
    if (_disposed || !_wantsPlay || current == null) return;
    store.logDiagnostic('播放流错误 ${current!.name}');
    if (store.smartAudio) {
      _lastAdvanceAt = DateTime.fromMillisecondsSinceEpoch(0);
      _recoverStall();
    } else {
      error = '播放中断，网络或解析服务异常';
      buffering = false;
      _notify();
    }
  }

  Future<void> pauseByUser() async {
    _wantsPlay = false;
    _generation++;
    _stopStallTimer();
    await _player.pause();
    playing = false;
    buffering = false;
    _notify();
  }

  Future<void> _stage(String stage, Song song, Future<void> Function() run) {
    final hook = debugPlayerStage;
    return hook != null ? hook(stage, song) : run();
  }

  Future<void> _playAt(int i,
      {Duration resumeAt = Duration.zero,
      Quality? qualityOverride,
      bool countPlay = true}) async {
    if (_disposed || i < 0 || i >= queue.length) return;
    // AutoMix: a track change while the old song is sounding
    // fades the old one out (once the new address is resolved,
    // so resolving never leaves silence) and fades the new one
    // in. Recovery restarts and resumes never fade.
    final crossfade = store.autoMix &&
        countPlay &&
        resumeAt == Duration.zero &&
        _startedSounding &&
        playing;
    index = i;
    final song = queue[i];
    final ticket = ++_generation;
    error = null;
    buffering = true;
    _startedSounding = false;
    _wantsPlay = true;
    if (_history.isEmpty || _history.last != i) _history.add(i);
    _ensureStallTimer();
    if (countPlay) _recoveryAttempts = 0;
    activeQuality = qualityOverride ?? store.quality;
    lyricLines = [];
    lyricsInstrumental = false;
    lyricsLoading = debugResolve == null && !store.offline;
    position = resumeAt;
    _lastAdvancePosition = resumeAt;
    _lastAdvanceAt = DateTime.now();
    duration = Duration(milliseconds: song.durationMS);
    _notify();
    // Lyrics are a side fetch; the test seam for resolution also
    // stands in for it so tests stay off the network.
    if (debugResolve == null && !store.offline) {
      Api.lyrics(song).then((sheet) {
        if (ticket == _generation && !_disposed) {
          lyricLines = sheet.lines;
          lyricsInstrumental = sheet.isInstrumental;
          lyricsLoading = false;
          _notify();
        }
      }).catchError((_) {
        if (ticket == _generation && !_disposed) {
          lyricsLoading = false;
          _notify();
        }
      });
    }
    try {
      final local = store.downloads
          .where((s) =>
              s.localPath != null &&
              (s.id == song.id ||
                  (s.line == song.line && s.handle == song.handle)))
          .firstOrNull;
      String? localPath;
      for (final candidate in [song.localPath, local?.localPath]) {
        if (candidate == null) continue;
        final f = File(candidate);
        if (f.existsSync() && f.lengthSync() > 0) {
          localPath = candidate;
          break;
        }
      }
      String address;
      playingLocal = localPath != null;
      if (localPath != null) {
        address = localPath;
      } else if (store.offline) {
        throw Exception('离线模式，只显示已下载');
      } else if (_prefetchedID == song.id &&
          _prefetchedAddress != null &&
          _prefetchedQuality == activeQuality) {
        address = _prefetchedAddress!;
        // Prefetch resolved detailed: badge the actual tier.
        if (_prefetchedActualQuality != null) {
          activeQuality = _prefetchedActualQuality!;
        }
      } else {
        address = await _resolveWithFallback(song, activeQuality, ticket);
      }
      // A newer tap supersedes this attempt at every step: after
      // each await, a stale attempt must not load, adjust or
      // start its song over the newer one, nor count as played.
      if (ticket != _generation || _disposed) return;
      buffering = true;
      _notify();
      final mediaItem = MediaItem(
        id: song.id,
        title: song.name,
        artist: song.artist,
        album: song.album,
        duration: song.durationMS > 0
            ? Duration(milliseconds: song.durationMS)
            : null,
        artUri: (song.cover == null || song.cover!.isEmpty)
            ? null
            : Uri.tryParse(sodaCoverUrl(song.cover)!),
      );
      if (crossfade) {
        await _rampVolume(_effectiveVolume, 0, ticket, song);
        if (ticket != _generation || _disposed) return;
      }
      Future<void> load(String addr) => _stage(
            'setAudioSource',
            song,
            () => _player.setAudioSource(
              addr.startsWith('http')
                  ? AudioSource.uri(Uri.parse(addr), tag: mediaItem)
                  : AudioSource.file(addr, tag: mediaItem),
            ),
          );
      try {
        await load(address);
      } catch (_) {
        if (address.startsWith('http') || store.offline) rethrow;
        // Corrupt local file must not brick the song: fall back online.
        if (ticket != _generation || _disposed) return;
        playingLocal = false;
        address = await _resolveWithFallback(song, activeQuality, ticket);
        if (ticket != _generation || _disposed) return;
        await load(address);
      }
      if (ticket != _generation || _disposed) return;
      await _stage('setVolume', song,
          () => _player.setVolume(crossfade ? 0 : _effectiveVolume));
      if (ticket != _generation || _disposed) return;
      await _stage('setSpeed', song, () => _player.setSpeed(speed));
      if (ticket != _generation || _disposed) return;
      if (resumeAt > Duration.zero) {
        await _player.seek(resumeAt);
        if (ticket != _generation || _disposed) return;
      }
      if (!_wantsPlay) {
        buffering = false;
        _notify();
        return;
      }
      await _stage('play', song, () => _player.play());
      if (ticket != _generation || _disposed) return;
      _startedSounding = true;
      _lastAdvancePosition = resumeAt;
      _lastAdvanceAt = DateTime.now();
      // Playback has actually started; count it once for this
      // attempt. Pausing and resuming the same attempt, a failed
      // attempt and a superseded attempt never add a count.
      if (countPlay && _recordedTicket != ticket) {
        _recordedTicket = ticket;
        store.recordPlay(song, context: playContext);
      }
      if (crossfade) {
        unawaited(_rampVolume(0, _effectiveVolume, ticket, song));
      }
    } catch (e) {
      if (ticket != _generation || _disposed) return;
      buffering = false;
      playing = false;
      _wantsPlay = false;
      _stopStallTimer();
      unawaited(_player.stop().catchError((_) {}));
      error = store.offline
          ? '离线模式，这首还没下载'
          : (e is ApiException && e.isConnectivity)
              ? '网络不给力，检查后重试'
              : '这首歌暂时播不了，换条线路播';
      store.logDiagnostic('播放失败 ${song.name}');
      _notify();
    }
  }

  Future<String> _resolveWithFallback(
      Song song, Quality picked, int ticket) async {
    final ladder =
        store.smartAudio ? SmartAudioEngine.fallbackLadder(picked) : [picked];
    Object? lastError;
    for (final tier in ladder) {
      try {
        if (debugResolve != null) {
          final address = await debugResolve!(song, tier);
          activeQuality = tier;
          return address;
        }
        final stream = await Api.resolveDetailed(song, tier);
        // Badge shows the tier that actually arrived.
        activeQuality = stream.actualQuality;
        return stream.url;
      } catch (e) {
        lastError = e;
        if (ticket != _generation || _disposed) rethrow;
      }
    }
    throw lastError ?? Exception('resolve failed');
  }

  /// Volume ramp for AutoMix on the single existing player:
  /// ten steps over half a second, abandoned the moment a newer
  /// attempt (or a pause) supersedes this ticket.
  Future<void> _rampVolume(
      double from, double to, int ticket, Song song) async {
    const steps = 10;
    for (var step = 1; step <= steps; step++) {
      if (ticket != _generation || _disposed) return;
      try {
        final value = from + (to - from) * step / steps;
        await _stage('setVolume', song, () => _player.setVolume(value));
      } catch (_) {
        return;
      }
      if (step < steps) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  void _ensureStallTimer() {
    _stallTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      _stallTick();
    });
  }

  void _stopStallTimer() {
    _stallTimer?.cancel();
    _stallTimer = null;
  }

  void _stallTick() {
    if (_disposed || !_wantsPlay || _recovering || current == null) return;
    // AutoMix: start the next track inside the last second so
    // the fade-out overlaps the tail instead of cutting in after
    // a silent gap. Once per attempt, never for repeat-one,
    // sleep-after-song, or a queue with nowhere to go.
    if (store.autoMix &&
        playing &&
        !sleepAfterSong &&
        repeat != RepeatMode.one &&
        queue.length > 1 &&
        (shuffle || index + 1 < queue.length || repeat == RepeatMode.all) &&
        duration > Duration.zero &&
        _autoMixFiredTicket != _generation) {
      final remaining = duration - position;
      if (remaining > Duration.zero &&
          remaining <= const Duration(milliseconds: 900)) {
        _autoMixFiredTicket = _generation;
        next(auto: true);
        return;
      }
    }
    if ((position - _lastAdvancePosition).abs() >=
        const Duration(milliseconds: 250)) {
      _lastAdvancePosition = position;
      _lastAdvanceAt = DateTime.now();
      if (buffering) buffering = false;
      _maybePrefetchNext();
      return;
    }
    if (!store.smartAudio || debugResolve != null || !_startedSounding) return;
    final nearEnd = duration > Duration.zero &&
        duration - position < const Duration(seconds: 2);
    if (nearEnd) return;
    if (DateTime.now().difference(_lastAdvanceAt) >=
        SmartAudioEngine.stallRecoverAfter(_recoveryAttempts)) {
      _recoverStall();
    }
  }

  Future<void> _recoverStall() async {
    final song = current;
    if (song == null || _recovering) return;
    if (_recoveryAttempts >= 3) {
      if (queue.length > 1 && repeat != RepeatMode.one) {
        _recoveryAttempts = 0;
        await next(auto: true);
      } else {
        _wantsPlay = false;
        buffering = false;
        error = '播放中断，网络或解析服务异常';
        _notify();
      }
      return;
    }
    _recovering = true;
    _recoveryAttempts++;
    buffering = true;
    _notify();
    final resume = position;
    final tier =
        SmartAudioEngine.recoveryQuality(store.quality, _recoveryAttempts);
    _prefetchedID = null;
    _prefetchedAddress = null;
    try {
      await _playAt(index,
          resumeAt: resume, qualityOverride: tier, countPlay: false);
    } finally {
      _recovering = false;
      _lastAdvancePosition = resume;
      _lastAdvanceAt = DateTime.now();
    }
  }

  void _maybePrefetchNext() {
    if (!store.smartAudio || debugResolve != null || store.offline) return;
    if (queue.length < 2 || repeat == RepeatMode.one) return;
    final remaining = duration - position;
    final bufferedAhead = _bufferedPosition - position;
    if (!SmartAudioEngine.shouldPrefetch(
        remaining: remaining,
        bufferedAhead: bufferedAhead,
        quality: store.quality)) {
      return;
    }
    if (shuffle) return;
    if (index + 1 >= queue.length && repeat != RepeatMode.all) return;
    final nextIndex = (index + 1) % queue.length;
    if (nextIndex < 0) return;
    final nextSong = queue[nextIndex];
    if (_prefetchedID == nextSong.id) return;
    _prefetchedID = nextSong.id;
    _prefetchedAddress = null;
    _prefetchedActualQuality = null;
    _prefetchedQuality = store.quality;
    Api.resolveDetailed(nextSong, store.quality).then((stream) {
      if (_prefetchedID == nextSong.id) {
        _prefetchedAddress = stream.url;
        _prefetchedActualQuality = stream.actualQuality;
      }
    }).catchError((_) {
      if (_prefetchedID == nextSong.id) _prefetchedID = null;
    });
  }

  void _onCompleted() {
    if (_disposed) return;
    // Natural end of the song, recorded once per attempt;
    // a repeated state event for the same attempt is not
    // a second completion.
    final finished = current;
    if (finished != null && _completedTicket != _generation) {
      _completedTicket = _generation;
      Soda30Data.instance.recordEvent(SodaEventType.trackCompleted, finished,
          source: 'player');
    }
    if (sleepAfterSong) {
      sleepAfterSong = false;
      _wantsPlay = false;
      _stopStallTimer();
      _player.pause();
      _notify();
      return;
    }
    if (repeat == RepeatMode.one) {
      final song = current;
      final ticket = _generation;
      () async {
        try {
          if (_disposed || ticket != _generation) return;
          await _player.seek(Duration.zero);
          if (_disposed || ticket != _generation) return;
          await _player.play();
          // A finished song starting over is a new play.
          if (!_disposed && ticket == _generation && song != null) {
            _completedTicket = -1;
            store.recordPlay(song, context: playContext);
          }
        } catch (_) {
          // The next state event surfaces any real failure.
        }
      }();
    } else {
      next(auto: true);
    }
  }

  Future<void> toggle() async {
    if (current == null) return;
    if (playing || buffering) {
      await pauseByUser();
    } else if (error != null) {
      await _playAt(index);
    } else {
      _wantsPlay = true;
      _ensureStallTimer();
      _lastAdvancePosition = position;
      _lastAdvanceAt = DateTime.now();
      if (duration > Duration.zero &&
          position >= duration - const Duration(milliseconds: 300)) {
        await _player.seek(Duration.zero);
        position = Duration.zero;
      }
      try {
        await _player.setVolume(_effectiveVolume);
      } catch (_) {}
      await _player.play();
      _startedSounding = true;
    }
  }

  Future<void> next({bool auto = false}) async {
    if (queue.isEmpty) return;
    // A manual next before the natural end is a skip; the
    // automatic advance after completion is not.
    final leaving = current;
    if (!auto && leaving != null && _startedSounding) {
      Soda30Data.instance
          .recordEvent(SodaEventType.trackSkipped, leaving, source: 'player');
    }
    if (shuffle && queue.length > 1) {
      var i = index;
      while (i == index) {
        i = Random().nextInt(queue.length);
      }
      await _playAt(i);
      return;
    }
    if (index + 1 < queue.length) {
      await _playAt(index + 1);
    } else if (repeat == RepeatMode.all || !auto) {
      await _playAt(0);
    }
  }

  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      return;
    }
    if (shuffle && _history.length > 1) {
      _history.removeLast();
      await _playAt(_history.last);
      return;
    }
    await _playAt(index - 1 < 0 ? queue.length - 1 : index - 1);
  }

  Future<void> seek(Duration target) async {
    position = target;
    _lastAdvancePosition = target;
    _lastAdvanceAt = DateTime.now();
    _notify();
    await _player.seek(target);
    _notify();
  }

  Future<void> setVolume(double v) async {
    volume = v.clamp(0.0, 1.0);
    saveState();
    await _player.setVolume(_effectiveVolume);
    _notify();
  }

  Future<void> setSpeed(double v) async {
    speed = v;
    saveState();
    await _player.setSpeed(v);
    _notify();
  }

  void setSleepTimer(int? minutes, {bool afterSong = false}) {
    _sleepTimer?.cancel();
    sleepAfterSong = afterSong;
    sleepEndsAt =
        minutes == null ? null : DateTime.now().add(Duration(minutes: minutes));
    if (minutes != null) {
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        sleepEndsAt = null;
        pauseByUser();
      });
    }
    _notify();
  }

  void removeFromQueue(int i) {
    if (i < 0 || i >= queue.length) return;
    Soda30Data.instance
        .recordEvent(SodaEventType.queueChanged, queue[i], source: 'remove');
    final removingCurrent = i == index;
    queue.removeAt(i);
    if (i < index) {
      index--;
    } else if (removingCurrent) {
      // The playing entry is gone: stop rather than let the
      // highlight slide onto a song that is not sounding.
      index = -1;
      _generation++;
      _wantsPlay = false;
      _stopStallTimer();
      sleepAfterSong = false;
      duration = Duration.zero;
      error = null;
      playing = false;
      buffering = false;
      lyricLines = [];
      lyricsInstrumental = false;
      lyricsLoading = false;
      position = Duration.zero;
      _player.stop();
    }
    _notify();
  }

  /// [to] is the final position (the reorder callback's
  /// pre-removal index is adjusted by the caller). The playing
  /// entry stays the playing entry wherever it moves.
  void moveInQueue(int from, int to) {
    if (from < 0 || from >= queue.length) return;
    final target = to.clamp(0, queue.length - 1);
    if (target == from) return;
    Soda30Data.instance
        .recordEvent(SodaEventType.queueChanged, queue[from], source: 'move');
    final song = queue.removeAt(from);
    queue.insert(target, song);
    if (index == from) {
      index = target;
    } else if (from < index && target >= index) {
      index--;
    } else if (from > index && target <= index) {
      index++;
    }
    _notify();
  }

  /// Index of the active line for the current position. A
  /// harmony line starting inside the main line must not steal
  /// the highlight, and a same-timestamp second line must not
  /// hide the original: walk back to the main line.
  int get lyricIndex => activeLyricIndex(lyricLines, position);

  @visibleForTesting
  static int activeLyricIndex(List<LyricLine> lines, Duration at) {
    if (lines.isEmpty) return -1;
    final t = at.inMilliseconds / 1000;
    var low = 0, high = lines.length - 1, result = -1;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (lines[mid].time <= t) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (result < 0) return -1;
    var index = result;
    while (index > 0 &&
        (lines[index].isBackground ||
            lines[index].time == lines[index - 1].time)) {
      index--;
    }
    return lines[index].isBackground && index == result ? -1 : index;
  }

  /// File name for a downloaded song: readable title and artist
  /// plus a hash of the song identity, so two songs that share a
  /// title and artist never share (or overwrite) one file.
  @visibleForTesting
  static String downloadFileName(Song song, String ext) {
    var safe = '${song.name} - ${song.artist}'
        .replaceAll(RegExp(r'[\/:*?"<>|\x00-\x1F]'), '_')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    if (safe.isEmpty) safe = '歌曲';
    final runes = safe.runes.toList();
    if (runes.length > 60) safe = String.fromCharCodes(runes.take(60)).trim();
    return '$safe-${_stableHash(song.id)}.$ext';
  }

  static String _downloadExt(String address) {
    final path = Uri.tryParse(address)?.path.toLowerCase() ?? '';
    for (final ext in const ['flac', 'm4a', 'aac', 'ogg', 'wav']) {
      if (path.endsWith('.$ext')) return ext;
    }
    return 'mp3';
  }

  /// Concurrent taps for the same song share one download.
  Future<String?> downloadSong(Song song) {
    final running = _downloadsInFlight[song.id];
    if (running != null) return running;
    final future = _downloadSong(song);
    _downloadsInFlight[song.id] = future;
    return future.whenComplete(() {
      if (identical(_downloadsInFlight[song.id], future)) {
        _downloadsInFlight.remove(song.id);
      }
    });
  }

  Future<String?> _downloadSong(Song song) async {
    final sameId = store.downloads.where((s) => s.id == song.id).toList();
    for (final existing in sameId) {
      final path = existing.localPath;
      if (path == null) continue;
      final file = File(path);
      if (file.existsSync() && file.lengthSync() > 0 && _looksLikeAudio(file)) {
        if (sameId.length > 1) {
          final others = sameId.where((s) => !identical(s, existing)).toList();
          store.downloads
              .removeWhere((s) => s.id == song.id && !identical(s, existing));
          final stillUsed = store.downloads
              .map((s) => s.localPath)
              .whereType<String>()
              .toSet();
          for (final other in others) {
            final otherPath = other.localPath;
            if (otherPath == null || stillUsed.contains(otherPath)) continue;
            try {
              final otherFile = File(otherPath);
              if (await otherFile.exists()) await otherFile.delete();
            } catch (_) {}
          }
          await store.save();
        }
        return path;
      }
    }
    // Records whose file is gone (or empty) are dropped up front
    // so the list never claims a download that is not on disk,
    // whatever happens to this attempt.
    final stalePaths =
        sameId.map((s) => s.localPath).whereType<String>().toSet();
    if (sameId.isNotEmpty) {
      store.downloads.removeWhere((s) => s.id == song.id);
    }
    var committed = false;
    File? tempFile;
    File? finalFile;
    try {
      final address = await (debugResolve?.call(song, store.downloadQuality) ??
          Api.resolve(song, store.downloadQuality));
      if (!address.startsWith('http')) {
        // Already a local file: record it as the download so the
        // list and the disk agree.
        final local = File(address);
        if (!await local.exists() || await local.length() == 0) {
          throw const ApiException(ApiErrorKind.network, '下载失败，请重试');
        }
        final saved = Song.fromJson(song.toJson())..localPath = address;
        store.downloads.insert(0, saved);
        await store.save();
        if (store.saveError != null) {
          store.downloads.removeWhere((s) => s.id == song.id);
          throw const ApiException(ApiErrorKind.network, '下载保存失败，请重试');
        }
        committed = true;
        Soda30Data.instance.recordEvent(
            SodaEventType.downloadCompleted, song,
            source: 'local');
        return address;
      }
      final folder = debugDownloadsDirectory ??
          Directory(
              '${(await getApplicationDocumentsDirectory()).path}/Downloads');
      await folder.create(recursive: true);
      await _cleanDownloadTemps(folder);
      final ext = _downloadExt(address);
      final baseName = downloadFileName(song, ext);
      final stem = baseName.substring(0, baseName.length - ext.length - 1);
      var candidate = File('${folder.path}/$baseName');
      var suffix = 1;
      // Never overwrite an existing file: it may belong to
      // another record, or be a finished download whose record
      // was lost. Take the next free name instead.
      while (await candidate.exists()) {
        suffix++;
        candidate = File('${folder.path}/$stem-$suffix.$ext');
      }
      finalFile = candidate;
      tempFile = File(
          '${folder.path}/.soda-$baseName.part-${_tempCounter++}-${DateTime.now().microsecondsSinceEpoch}');
      _activeTempPaths.add(tempFile.path);
      downloadProgress = 0;
      _notify();
      final client = Api._newClient();
      IOSink? sink;
      try {
        final res = await client
            .send(http.Request('GET', Uri.parse(address)))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) {
          await res.stream.drain<void>().timeout(
                const Duration(seconds: 5),
                onTimeout: () {},
              );
          throw ApiException(
            ApiErrorKind.http,
            '下载失败（${res.statusCode}）',
            statusCode: res.statusCode,
          );
        }
        final total = res.contentLength ?? 0;
        var received = 0;
        sink = tempFile.openWrite();
        // Idle timeout: a stalled body fails instead of hanging,
        // while a slow but moving download is left alone.
        await for (final chunk
            in res.stream.timeout(const Duration(seconds: 30))) {
          received += chunk.length;
          sink.add(chunk);
          if (total > 0) {
            downloadProgress = received / total;
            _notify();
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;
        if (received == 0 || (total > 0 && received != total)) {
          throw const ApiException(ApiErrorKind.network, '下载不完整，请重试');
        }
        if (!_looksLikeAudio(tempFile)) {
          throw const ApiException(ApiErrorKind.network, '下载到的不是音频，请重试');
        }
      } on TimeoutException {
        throw const ApiException(ApiErrorKind.timeout, '下载超时，请重试');
      } on SocketException {
        throw const ApiException(ApiErrorKind.network, '网络不给力，检查后重试');
      } on http.ClientException {
        throw const ApiException(ApiErrorKind.network, '网络不给力，检查后重试');
      } finally {
        client.close();
        if (sink != null) {
          try {
            await sink.close();
          } catch (_) {}
        }
      }
      // Same-folder rename: the finished file appears whole, or
      // not at all. A partial file never looks downloaded.
      await tempFile.rename(finalFile.path);
      _activeTempPaths.remove(tempFile.path);
      tempFile = null;
      final saved = Song.fromJson(song.toJson())..localPath = finalFile.path;
      store.downloads.insert(0, saved);
      await store.save();
      if (store.saveError != null) {
        store.downloads.removeWhere((s) => s.id == song.id);
        throw const ApiException(ApiErrorKind.network, '下载保存失败，请重试');
      }
      committed = true;
      Soda30Data.instance
          .recordEvent(SodaEventType.downloadCompleted, song, source: 'download');
      return finalFile.path;
    } finally {
      // Clean only what this attempt created: its temp file, and
      // its final file when the record could not be kept. Files
      // belonging to other records are never touched here.
      if (tempFile != null) {
        _activeTempPaths.remove(tempFile.path);
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
      if (!committed && finalFile != null) {
        final referenced =
            store.downloads.any((s) => s.localPath == finalFile!.path);
        if (!referenced) {
          try {
            if (await finalFile.exists()) await finalFile.delete();
          } catch (_) {}
        }
      }
      // Replaced or stale files go away once no record points at
      // them; a path another record still uses stays.
      final stillUsed =
          store.downloads.map((s) => s.localPath).whereType<String>().toSet();
      for (final path in stalePaths) {
        if (stillUsed.contains(path)) continue;
        if (committed && path == finalFile?.path) continue;
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      if (sameId.isNotEmpty && !committed) {
        // Persist the removal of the stale records.
        await store.save();
      }
      if (_downloadsInFlight.length <= 1) {
        downloadProgress = -1;
      }
      _notify();
    }
  }

  /// Removes leftover temp files from downloads a killed process
  /// never finished. Only our own marker names are touched.
  Future<void> _cleanDownloadTemps(Directory folder) async {
    try {
      await for (final entry in folder.list()) {
        if (entry is! File) continue;
        final name = entry.path.split(RegExp(r'[/\\]')).last;
        if (!_isDownloadTempName(name)) continue;
        // A download running right now owns its temp file.
        if (_activeTempPaths.contains(entry.path)) continue;
        try {
          await entry.delete();
        } catch (_) {}
      }
    } catch (_) {
      // Cleanup is best-effort; the download itself proceeds.
    }
  }

  Future<String?> downloadCurrent() async {
    final song = current;
    if (song == null) return null;
    return downloadSong(song);
  }
}

// ---------------------------- glass design ---------------------------------

/// Liquid-glass surface: backdrop blur, translucent fill, bright top
/// edge and a soft shadow, matching the iOS floating capsules.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = SodaLayout.cardRadius,
    this.padding,
    this.blur = 24,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final double blur;

  @override
  Widget build(BuildContext context) {
    // UI 3.0: floating chrome uses the deep-glass surface. A zero blur
    // keeps the layered fill and shadow without a backdrop filter.
    return SodaSurface(
      radius: radius,
      padding: padding,
      blur: blur > 0,
      child: child,
    );
  }
}

/// Cover CDNs still hand out plain-http artwork URLs.
/// Android blocks cleartext by default, so those covers
/// silently never loaded there while https ones did.
/// Upgrade at display time so stored songs heal too.
String? sodaCoverUrl(String? url) {
  if (url == null || url.isEmpty) return url;
  if (url.startsWith('http://')) {
    return 'https://${url.substring('http://'.length)}';
  }
  return url;
}

class Cover extends StatelessWidget {
  const Cover({super.key, this.url, this.size = 52, this.radius});
  final String? url;
  final double size;

  /// Null follows iOS CoverView: 10 up to 60pt, 18 above it.
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final r = radius ?? (size > 60 ? 18.0 : 10.0);
    final shape = BorderRadius.circular(r);
    final placeholder = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            context.sodaAccentLight.withValues(alpha: 0.35),
            context.sodaAccentDeep.withValues(alpha: 0.45),
          ],
        ),
      ),
      child: Icon(
        CupertinoIcons.music_note,
        color: Colors.white.withValues(alpha: 0.85),
        size: size * 0.4,
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: shape,
        // Row-size artwork has no shadow: a blurred shadow
        // per row costs the scroll a compositing pass each.
        boxShadow: [
          if (size > 60)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          if (size > 60)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 22,
              offset: const Offset(0, 10),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: Stack(
          fit: StackFit.expand,
          children: [
            placeholder,
            if (url != null)
              AnimatedSwitcher(
                duration: SodaMotion.of(context, SodaMotion.standard),
                child: Image.network(
                  sodaCoverUrl(url)!,
                  key: ValueKey(sodaCoverUrl(url)),
                  fit: BoxFit.cover,
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                      .round()
                      .clamp(96, 1200),
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            // Hairline edge plus a faint top highlight, so pale
            // artwork still separates from a pale page.
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: shape,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.center,
                  colors: [
                    Colors.white.withValues(alpha: 0.10),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
                border: Border.all(
                  color: Colors.black.withValues(alpha: 0.07),
                  width: 0.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS SongRow: 52 artwork, 12 spacing, body-medium title,
/// footnote artist, caption2 duration, 68 min height, playing
/// row on a pale accent gradient (radius 14) with a waveform.
class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.song,
    required this.onTap,
    this.playing = false,
    this.trailing,
    this.liked,
    this.onLike,
    this.outerInset = 10,
    this.index,
    this.equalizerPlaying = true,
    this.subtitleOverride,
  });
  final Song song;
  final VoidCallback onTap;
  final bool playing;
  final Widget? trailing;

  /// When [onLike] is set the row shows the iOS heart button
  /// (36x44) after the duration, like the iOS row.
  final bool? liked;
  final VoidCallback? onLike;

  /// Horizontal padding outside the playing highlight; rows
  /// already inside a card pass 0.
  final double outerInset;

  /// Track number shown before the artwork on detail pages;
  /// null keeps the plain library/search row.
  final int? index;

  /// Whether the playing row's equalizer actually animates;
  /// a paused current song keeps its highlight, bars at rest.
  final bool equalizerPlaying;

  /// Artist ranking rows name the album under the title
  /// instead of repeating the artist.
  final String? subtitleOverride;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = context.sodaAccent;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: outerInset),
      child: SodaPressable(
        radius: 14,
        onTap: onTap,
        semanticLabel: '${song.name}，${song.artist}',
        child: AnimatedContainer(
          duration: SodaMotion.of(context, SodaMotion.fast),
          curve: SodaMotion.enter,
          constraints: const BoxConstraints(minHeight: SodaLayout.rowHeight),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: playing
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(
                    colors: [
                      context.sodaAccent.withValues(alpha: 0.11),
                      context.sodaAccent.withValues(alpha: 0.04),
                    ],
                  ),
                  border: Border.all(
                    color: context.sodaAccent.withValues(alpha: 0.18),
                    width: 0.5,
                  ),
                )
              : null,
          child: Row(
            children: [
              if (index != null) ...[
                SizedBox(
                  width: 28,
                  child: Text(
                    '${index! + 1}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: playing
                          ? accent
                          : scheme.onSurfaceVariant.withValues(alpha: 0.75),
                    ),
                  ),
                ),
                const SizedBox(width: SodaLayout.xs),
              ],
              Cover(url: song.cover, size: SodaLayout.trackArtwork),
              const SizedBox(width: SodaLayout.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      song.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight:
                            playing ? FontWeight.w600 : FontWeight.w500,
                        letterSpacing: -0.2,
                        height: 1.25,
                        color: playing ? accent : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitleOverride ?? song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: SodaLayout.sm),
              if (trailing != null)
                trailing!
              else if (playing)
                SodaEqualizer(color: accent, playing: equalizerPlaying)
              else
                Text(
                  song.durationText,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
              if (onLike != null)
                SizedBox(
                  width: 36,
                  height: SodaLayout.touchTarget,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: liked == true ? '取消喜欢' : '我喜欢',
                    onPressed: onLike,
                    icon: Icon(
                      liked == true
                          ? CupertinoIcons.heart_fill
                          : CupertinoIcons.heart,
                      size: 19,
                      color: liked == true ? accent : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              // Visible share entry on every song row, like
              // the iOS ellipsis menu.
              SizedBox(
                width: 36,
                height: SodaLayout.touchTarget,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: '分享歌曲',
                  onPressed: () =>
                      shareSodaPayload(SodaSharePayload.song(song)),
                  icon: Icon(
                    CupertinoIcons.share,
                    size: 19,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS SodaSectionHeader: title2 bold, footnote subtitle.
class SectionHeader extends StatelessWidget {
  const SectionHeader(
      {super.key, required this.title, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      // Trailing actions sit on the title baseline, not the
      // top of the two-line block.
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  height: 1.15,
                  color: scheme.onSurface,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: SodaLayout.md),
          trailing!,
        ],
      ],
    );
  }
}

/// iOS SodaQuickAction: 38 icon tile radius 10, headline title,
/// caption detail, count top-right, min height 112, padding 16,
/// card radius 18.
class QuickAction extends StatelessWidget {
  const QuickAction({
    super.key,
    required this.title,
    required this.detail,
    required this.icon,
    required this.onTap,
    this.count,
    this.emphasized = false,
  });
  final String title;
  final String detail;
  final IconData icon;
  final VoidCallback onTap;
  final int? count;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    return SodaPressable(
      radius: SodaLayout.cardRadius,
      onTap: onTap,
      semanticLabel: title,
      child: SodaSurface(
        hoverLift: true,
        accented: emphasized,
        child: Container(
          constraints: const BoxConstraints(minHeight: 120),
          padding: const EdgeInsets.all(SodaLayout.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(SodaLayout.controlRadius),
                      gradient: emphasized ? context.sodaAccentGradient : null,
                      color: emphasized
                          ? null
                          : context.sodaAccentSoft
                              .withValues(alpha: dark ? 0.24 : 0.78),
                    ),
                    child: Icon(
                      icon,
                      size: 19,
                      color: emphasized ? Colors.white : context.sodaAccent,
                    ),
                  ),
                  const Spacer(),
                  if (count != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: scheme.onSurface.withValues(alpha: 0.045),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '$count',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  Icon(
                    CupertinoIcons.arrow_up_right,
                    size: 13,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                ],
              ),
              const SizedBox(height: SodaLayout.md),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS SodaChip: capsule, 44 min height, gradient when selected.
/// A null [onTap] disables the chip (dimmed, not tappable).
class SodaChip extends StatelessWidget {
  const SodaChip({
    super.key,
    required this.title,
    required this.onTap,
    this.icon,
    this.selected = false,
  });
  final String title;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? Colors.white : scheme.onSurface;
    return SodaPressable(
      radius: 999,
      onTap: onTap,
      semanticLabel: title,
      selected: selected,
      child: AnimatedOpacity(
        duration: SodaMotion.of(context, SodaMotion.fast),
        opacity: onTap == null ? 0.45 : 1,
        child: AnimatedContainer(
          duration: SodaMotion.of(context, SodaMotion.fast),
          curve: SodaMotion.enter,
          constraints: const BoxConstraints(minHeight: SodaLayout.touchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: selected ? context.sodaAccentGradient : null,
            color: selected ? null : scheme.surface.withValues(alpha: 0.9),
            border: Border.all(
              color: selected ? Colors.transparent : scheme.outline,
              width: 0.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                title,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS SodaResultCard: 58 artwork radius 14 (or circle), padding
/// 12, card radius 18, badge capsule, chevron.
class ResultCard extends StatelessWidget {
  const ResultCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.cover,
    this.circular = false,
    this.badge,
  });
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? cover;
  final bool circular;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, 0, SodaLayout.inset, SodaLayout.sm),
      child: SodaPressable(
        radius: SodaLayout.cardRadius,
        onTap: onTap,
        semanticLabel: '$title，$subtitle',
        child: SodaSurface(
          hoverLift: true,
          child: Container(
            padding: const EdgeInsets.all(SodaLayout.md),
            child: Row(
              children: [
                Cover(
                  url: cover,
                  size: 58,
                  radius: circular ? 999 : 14,
                ),
                const SizedBox(width: SodaLayout.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: SodaLayout.sm),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: context.sodaAccentSoft
                          .withValues(alpha: dark ? 0.25 : 0.8),
                    ),
                    child: Text(
                      badge!,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: context.sodaAccent,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 13,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// iOS SodaEmptyState: accent icon, headline, subheadline
/// message, 24 padding.
class SodaEmptyState extends StatelessWidget {
  const SodaEmptyState({
    super.key,
    required this.title,
    required this.icon,
    this.message,
  });
  final String title;
  final IconData icon;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: SodaLayout.xxl, vertical: SodaLayout.xxxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The icon sits on a soft accent disc so an empty
          // section reads as a designed state, not a gap.
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  context.sodaAccent.withValues(alpha: dark ? 0.30 : 0.18),
                  context.sodaAccent.withValues(alpha: dark ? 0.16 : 0.08),
                ],
              ),
              border: Border.all(
                color: context.sodaAccent.withValues(alpha: 0.22),
                width: 0.5,
              ),
            ),
            child: Icon(icon, size: 24, color: context.sodaAccent),
          ),
          const SizedBox(height: SodaLayout.lg),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
              color: scheme.onSurface,
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: SodaLayout.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// iOS PlayShuffleActions: two 54pt capsules, gradient play,
/// material shuffle, spacing 12.
class PlayShuffleActions extends StatelessWidget {
  const PlayShuffleActions({
    super.key,
    required this.songs,
    required this.player,
    this.playLabel = '播放',
    this.source = 'list',
  });
  final List<Song> songs;
  final PlayerCtl player;
  final String playLabel;
  final String source;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget capsule({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      required bool primary,
    }) {
      return Expanded(
        child: SodaPressable(
          radius: 999,
          onTap: onTap,
          semanticLabel: label,
          child: Container(
            height: 54,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              gradient: primary ? context.sodaAccentGradient : null,
              color: primary ? null : scheme.surface.withValues(alpha: 0.88),
              border: Border.all(
                color: primary
                    ? Colors.white.withValues(alpha: 0.28)
                    : scheme.outline,
                width: 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: primary
                      ? context.sodaAccent.withValues(alpha: 0.22)
                      : Colors.black.withValues(alpha: 0.10),
                  blurRadius: primary ? 10 : 8,
                  offset: Offset(0, primary ? 4 : 3),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 17,
                    color: primary ? Colors.white : (context.sodaAccent)),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: primary ? Colors.white : (context.sodaAccent),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        capsule(
          icon: CupertinoIcons.play_fill,
          label: playLabel,
          primary: true,
          onTap: songs.isEmpty
              ? null
              : () {
                  player.shuffle = false;
                  player.playQueue(songs, 0, source: source);
                },
        ),
        const SizedBox(width: SodaLayout.md),
        capsule(
          icon: CupertinoIcons.shuffle,
          label: '随机播放',
          primary: false,
          onTap: songs.isEmpty
              ? null
              : () {
                  player.shuffle = true;
                  player.playQueue(songs, Random().nextInt(songs.length), source: source);
                },
        ),
      ],
    );
  }
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}

// --------------------------------- app -------------------------------------

/// Native scroll feel everywhere: iOS-style bounce instead of
/// the Android glow, no overscroll indicator, and a scrollbar
/// only where a mouse expects one (Windows desktop).
class SodaScrollBehavior extends MaterialScrollBehavior {
  const SodaScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
          BuildContext context, Widget child, ScrollableDetails details) =>
      child;

  @override
  Widget buildScrollbar(
      BuildContext context, Widget child, ScrollableDetails details) {
    if (!Platform.isWindows) return child;
    return super.buildScrollbar(context, child, details);
  }
}

class SodaApp extends StatefulWidget {
  const SodaApp({super.key});
  @override
  State<SodaApp> createState() => _SodaAppState();
}

class _SodaAppState extends State<SodaApp> with WidgetsBindingObserver {
  final store = Store();
  late final player = PlayerCtl(store);
  final _navigatorKey = GlobalKey<NavigatorState>();
  String? _clipboardChecked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.systemBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    ApiExtra.loadAppliedLineConfig();
    Soda30Data.instance.load();
    store.load().then((_) async {
      await player.restoreState();
      player.applyEq();
      _checkClipboardShare();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    player.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboardShare();
    }
  }

  /// WeChat blocks every share-page domain tried, so
  /// sharing there rides a copy code: the recipient
  /// copies the share text, opens Soda, and the code
  /// is read off the clipboard here, once per code,
  /// never our own just-shared one.
  Future<void> _checkClipboardShare() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    final code = sodaShareCodeFromText(text);
    if (code == null || code == _clipboardChecked) return;
    _clipboardChecked = code;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('soda.shareLastShared') == code) return;
    if (prefs.getString('soda.shareClipboardHandled') == code) {
      return;
    }
    await prefs.setString('soda.shareClipboardHandled', code);
    final page = sodaDeepLinkPage('/share/d/$code',
        store: store, player: player);
    if (page == null) return;
    _navigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => page),
    );
  }

  @override
  void didChangePlatformBrightness() {
    store.setSystemBrightness(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final dark = store.themeSpec.dark;
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          statusBarBrightness: dark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: store.themeSpec.background,
          systemNavigationBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
        ));
        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'Soda',
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scrollBehavior: const SodaScrollBehavior(),
          theme: _theme(store.themeSpec),
          home: Shell(store: store, player: player),
          onGenerateInitialRoutes: (initialRoute) {
            final page = sodaDeepLinkPage(initialRoute,
                store: store, player: player);
            return [
              MaterialPageRoute(
                builder: (_) =>
                    page ?? Shell(store: store, player: player),
              ),
            ];
          },
          onGenerateRoute: (settings) {
            final page = sodaDeepLinkPage(settings.name ?? '',
                store: store, player: player);
            if (page == null) return null;
            return MaterialPageRoute(
                builder: (_) => page, settings: settings);
          },
        );
      },
    );
  }

  ThemeData _theme(SodaThemeSpec spec) {
    final dark = spec.dark;
    final palette = SodaPalette(spec);
    final onSurface = spec.text;
    final scheme = ColorScheme.fromSeed(
      seedColor: spec.accent,
      brightness: spec.brightness,
    ).copyWith(
      primary: spec.accent,
      onPrimary: spec.accent.computeLuminance() > 0.55
          ? const Color(0xFF191A1C)
          : Colors.white,
      primaryContainer: spec.mini,
      onPrimaryContainer: onSurface,
      secondary: spec.accent,
      surface: spec.card,
      onSurface: onSurface,
      onSurfaceVariant: spec.secondary,
      surfaceContainerLowest: spec.background,
      surfaceContainerLow: spec.card,
      surfaceContainer: spec.card,
      surfaceContainerHigh: spec.mini,
      surfaceContainerHighest: spec.mini,
      outline: onSurface.withValues(alpha: dark ? 0.22 : 0.14),
      outlineVariant: onSurface.withValues(alpha: 0.08),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: spec.brightness,
      colorScheme: scheme,
      extensions: [palette],
      // UI 3.0: one type ramp everywhere, visible keyboard focus,
      // quiet hover, deep-glass sheets and snackbars.
      textTheme: TextTheme(
        displaySmall: SodaType.largeTitle(scheme.onSurface),
        titleLarge: SodaType.title(scheme.onSurface),
        titleMedium: SodaType.headline(scheme.onSurface),
        bodyLarge: SodaType.body(scheme.onSurface),
        bodyMedium: SodaType.body(scheme.onSurface),
        bodySmall: SodaType.footnote(scheme.onSurfaceVariant),
        labelSmall: SodaType.caption(scheme.onSurfaceVariant),
      ),
      focusColor: spec.accent.withValues(alpha: 0.16),
      hoverColor: scheme.onSurface.withValues(alpha: 0.045),
      // No Material ripple: taps answer with a quiet highlight
      // and scale, like a native list, not a web button.
      highlightColor: scheme.onSurface.withValues(alpha: 0.06),
      splashColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      // Slide-and-parallax push on every platform, with
      // edge-swipe back where the platform supports it.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: spec.accent,
        selectionColor: spec.accent.withValues(alpha: 0.28),
        selectionHandleColor: spec.accent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: spec.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: spec.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: spec.background,
        foregroundColor: onSurface,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        backgroundColor: spec.card,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(SodaLayout.sheetRadius),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor:
            dark ? const Color(0xFF2A2C30) : const Color(0xFF232428),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(
          scheme.onSurface.withValues(alpha: 0.28),
        ),
        radius: const Radius.circular(999),
        thickness: WidgetStateProperty.all(5),
      ),
      scaffoldBackgroundColor: spec.background,
      fontFamilyFallback: const ['Microsoft YaHei UI', 'PingFang SC'],
      // Settings controls take the muted accent, as on iOS.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Colors.white : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? palette.accentMuted
              : null,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: palette.accentMuted,
        thumbColor: palette.accentMuted,
        inactiveTrackColor: scheme.outline,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.onSurface.withValues(alpha: 0.08),
        thickness: 0.5,
        space: 0.5,
      ),
      // Material controls that pages still reach for (dialogs,
      // settings rows, retry buttons, text fields) take the
      // same radii, hairlines and accent as the Soda widgets,
      // so no screen falls back to stock Material styling.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: spec.accent,
          foregroundColor: scheme.onPrimary,
          minimumSize: const Size(0, SodaLayout.touchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(0, SodaLayout.touchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          side: BorderSide(
            color: scheme.onSurface.withValues(alpha: 0.16),
            width: 0.5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: spec.accent,
          minimumSize: const Size(0, SodaLayout.touchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: scheme.onSurfaceVariant,
          hoverColor: scheme.onSurface.withValues(alpha: 0.05),
          highlightColor: scheme.onSurface.withValues(alpha: 0.07),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface.withValues(alpha: 0.72),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: scheme.onSurface.withValues(alpha: 0.08),
            width: 0.5,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: scheme.onSurface.withValues(alpha: 0.08),
            width: 0.5,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: spec.accent, width: 1.2),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.2,
          color: scheme.onSurface,
        ),
        subtitleTextStyle: TextStyle(
          fontSize: 13,
          height: 1.35,
          color: scheme.onSurfaceVariant,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: SodaLayout.lg),
        minTileHeight: 56,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: spec.accent,
        linearTrackColor: scheme.onSurface.withValues(alpha: 0.12),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          foregroundColor: scheme.onSurfaceVariant,
          selectedForegroundColor: scheme.onPrimary,
          selectedBackgroundColor: spec.accent,
          side: BorderSide(
            color: scheme.onSurface.withValues(alpha: 0.12),
            width: 0.5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  bool queueOpen = false;

  /// Owned here so Ctrl+K can focus the search field itself,
  /// not just switch to the search tab.
  final _searchFocus = FocusNode();
  bool _lineCheckDone = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _remindLineUpdate();
      await _remindBackup();
    });
  }

  /// When a newer line configuration is published, remind the
  /// user once per version; updating is their tap.
  Future<void> _remindLineUpdate() async {
    if (_lineCheckDone || !mounted) return;
    _lineCheckDone = true;
    final store = widget.store;
    final latest = await ApiExtra.checkLineConfigVersion();
    if (!mounted || latest == null) return;
    int numOf(String v) =>
        int.tryParse(RegExp(r'\d+').firstMatch(v)?.group(0) ?? '') ?? 0;
    if (numOf(latest) <= numOf(store.lineConfigVersion) ||
        latest == store.lineConfigDismissedVersion) {
      return;
    }
    final update = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('线路有更新'),
        content: Text('新的线路配置 $latest 已发布，很多歌播不了时更新一下就能恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (update == true) {
      try {
        store.lineConfigVersion = await ApiExtra.updateLineConfig();
        store.save();
        if (mounted) toast(context, '线路配置已更新 ${store.lineConfigVersion}');
      } catch (_) {
        if (mounted) toast(context, '更新失败，稍后再试');
      }
    } else {
      store.lineConfigDismissedVersion = latest;
      store.save();
    }
  }

  bool _backupCheckDone = false;

  /// Monthly backup reminder: the export entry lives on the
  /// 设置 tab (index 4 in the Soda 5.0 order), so that is
  /// where the reminder sends the user.
  Future<void> _remindBackup() async {
    if (_backupCheckDone || !mounted) return;
    _backupCheckDone = true;
    if (!widget.store.onboarded || !widget.store.backupDue()) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('该备份歌单了'),
        content: const Text(
            '已经一个月没导出歌单数据了，导出一份存好，换手机也不丢。在设置 → 通用里导出。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('去设置导出'),
          ),
        ],
      ),
    );
    if (mounted && go == true) _select(4);
  }

  void _select(int i) {
    if (i != tab) HapticFeedback.selectionClick();
    setState(() => tab = i);
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.store.onboarded) {
      return OnboardingPage(onDone: () {
        widget.store.onboarded = true;
        widget.store.save();
        setState(() {});
      });
    }
    // Soda 5.0 tab order: search, roam, Soda home, library, mine.
    // IndexedStack keeps every page's state while switching.
    final pages = [
      SearchPage(
        store: widget.store,
        player: widget.player,
        isActive: tab == 0,
        searchFocusNode: _searchFocus,
      ),
      RoamPage(
        store: widget.store,
        player: widget.player,
        isActive: tab == 1,
        onSearch: () => _select(0),
        onLibrary: () => _select(3),
      ),
      SodaHomePage(store: widget.store, player: widget.player),
      LibraryPage(store: widget.store, player: widget.player),
      SettingsPage(store: widget.store, player: widget.player),
    ];
    return AnimatedBuilder(
      animation: widget.player,
      builder: (context, _) {
        final player = widget.player;
        return CallbackShortcuts(
          // Desktop keyboard: Ctrl+K search, Ctrl+1..5 tabs, media keys.
          // Plain keys are left alone so text fields keep working.
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
              _select(0);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _searchFocus.requestFocus();
              });
            },
            for (var i = 0; i < sodaNavDestinations.length; i++)
              SingleActivator(
                [
                  LogicalKeyboardKey.digit1,
                  LogicalKeyboardKey.digit2,
                  LogicalKeyboardKey.digit3,
                  LogicalKeyboardKey.digit4,
                  LogicalKeyboardKey.digit5,
                ][i],
                control: true,
              ): () => _select(i),
            const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
                player.toggle,
            const SingleActivator(LogicalKeyboardKey.mediaTrackNext): () =>
                player.next(),
            const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious):
                player.previous,
            // Windows keyboard: queue,
            // transport and volume without leaving the keys.
            // Everything is Ctrl-chorded so text fields keep
            // their plain keys and cursor movement.
            const SingleActivator(LogicalKeyboardKey.keyQ, control: true): () {
              if (MediaQuery.sizeOf(context).width >=
                  SodaBreakpoints.expanded) {
                setState(() => queueOpen = !queueOpen);
              } else {
                // Narrow window: no side panel, so the queue
                // opens as a sheet instead of doing nothing.
                sodaShowQueueSheet(context,
                    store: widget.store, player: player);
              }
            },
            const SingleActivator(LogicalKeyboardKey.space, control: true):
                player.toggle,
            const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
                () => player.next(),
            const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
                player.previous,
            const SingleActivator(LogicalKeyboardKey.arrowUp, control: true):
                () => player.setVolume(
                    (player.volume + 0.1).clamp(0.0, 1.0).toDouble()),
            const SingleActivator(LogicalKeyboardKey.arrowDown, control: true):
                () => player.setVolume(
                    (player.volume - 0.1).clamp(0.0, 1.0).toDouble()),
          },
          child: Focus(
            autofocus: true,
            child: PopScope(
              // Android back: leave the queue / return to search first,
              // only exit the app from the search tab.
              canPop: tab == 0 && !queueOpen,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) return;
                if (queueOpen) {
                  setState(() => queueOpen = false);
                } else if (tab != 0) {
                  _select(0);
                }
              },
              child: Scaffold(
                body: SodaBackground(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final layout =
                          SodaBreakpoints.layoutFor(constraints.maxWidth);
                      final sideNav = SodaBreakpoints.usesSideNav(layout);
                      final showQueue = sideNav && queueOpen;
                      if (!sideNav && queueOpen) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) setState(() => queueOpen = false);
                        });
                      }
                      final content = _contentColumn(
                        context,
                        pages: pages,
                        layout: layout,
                        sideNav: sideNav,
                      );
                      if (!sideNav) return content;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: SodaBreakpoints.sideNavWidth,
                            child: SafeArea(
                              right: false,
                              child: SodaSideNav(
                                tab: tab,
                                onSelect: _select,
                                queueOpen: queueOpen,
                                queueCount: player.queue.length,
                                onToggleQueue: () =>
                                    setState(() => queueOpen = !queueOpen),
                              ),
                            ),
                          ),
                          Expanded(child: content),
                          AnimatedContainer(
                            duration:
                                SodaMotion.of(context, SodaMotion.standard),
                            curve: SodaMotion.enter,
                            width:
                                showQueue ? SodaBreakpoints.queuePanelWidth : 0,
                            child: showQueue
                                ? ClipRect(
                                    child: OverflowBox(
                                      alignment: Alignment.centerLeft,
                                      minWidth: SodaBreakpoints.queuePanelWidth,
                                      maxWidth: SodaBreakpoints.queuePanelWidth,
                                      child: SafeArea(
                                        left: false,
                                        child: SodaQueuePanel(
                                          songs: player.queue,
                                          currentIndex: player.index,
                                          playing: player.playing,
                                          onTapSong: (i) =>
                                              player.playQueue(player.queue, i),
                                          onRemove: player.removeFromQueue,
                                          onClose: () =>
                                              setState(() => queueOpen = false),
                                        ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _contentColumn(
    BuildContext context, {
    required List<Widget> pages,
    required SodaShellLayout layout,
    required bool sideNav,
  }) {
    final player = widget.player;
    final hasSong = player.current != null;
    // Bottom chrome height: capsule (+ mini player) on compact,
    // mini player alone when the side nav carries navigation.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final bottomInset = keyboardOpen
        ? 0.0
        : (sideNav ? (hasSong ? 84.0 : 16.0) : (hasSong ? 148.0 : 84.0)) +
            safeBottom;
    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: AdaptiveContent(
              maxWidth: SodaBreakpoints.contentMaxWidth(layout),
              child: SafeArea(
                bottom: false,
                child: IndexedStack(
                  index: tab,
                  children: [
                    for (var i = 0; i < pages.length; i++)
                      AnimatedOpacity(
                        opacity: tab == i ? 1 : 0,
                        duration: SodaMotion.of(context, SodaMotion.fast),
                        curve: SodaMotion.enter,
                        child: pages[i],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!keyboardOpen)
          Positioned(
            left: 0,
            right: 0,
            bottom: 12 + safeBottom,
            child: AdaptiveContent(
              shrinkHeight: true,
              maxWidth: SodaBreakpoints.contentMaxWidth(layout),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasSong) ...[
                      MiniPlayer(store: widget.store, player: player),
                      if (!sideNav) const SizedBox(height: SodaLayout.sm),
                    ],
                    if (!sideNav)
                      Glass(
                        radius: 999,
                        padding: const EdgeInsets.symmetric(
                          horizontal: SodaLayout.sm,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            // Five destinations share the capsule width
                            // evenly so narrow phones never overflow.
                            for (var i = 0; i < sodaNavDestinations.length; i++)
                              Expanded(child: _navItem(i)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _navItem(int i) {
    final destination = sodaNavDestinations[i];
    final selected = tab == i;
    final color = selected
        ? (context.sodaAccent)
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return SodaPressable(
      radius: 999,
      onTap: () => _select(i),
      semanticLabel: destination.label,
      selected: selected,
      child: AnimatedContainer(
        duration: SodaMotion.of(context, SodaMotion.fast),
        curve: SodaMotion.enter,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: selected
              ? LinearGradient(
                  colors: [
                    context.sodaAccent.withValues(alpha: 0.18),
                    context.sodaAccent.withValues(alpha: 0.08),
                  ],
                )
              : null,
          border: Border.all(
            color: selected
                ? context.sodaAccent.withValues(alpha: 0.22)
                : Colors.transparent,
            width: 0.5,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: selected ? 1.08 : 1,
              duration: SodaMotion.of(context, SodaMotion.fast),
              curve: SodaMotion.enter,
              child: Icon(destination.icon, size: 22, color: color),
            ),
            const SizedBox(height: 2),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS MiniPlayer bar: 30 artwork radius 9, title 12 semibold,
/// artist caption2, 44pt controls (prev/next 15 secondary, play
/// 16 on a pale circle).
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  double _dragDx = 0;
  double _dragDy = 0;
  double _miniDx = 0;
  double _miniDy = 0;
  bool _miniDragging = false;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  Widget build(BuildContext context) {
    final song = player.current!;
    final scheme = Theme.of(context).colorScheme;
    void open() => Navigator.of(context).push(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => PlayerPage(store: store, player: player),
          ),
        );
    Widget control(IconData icon, double size, VoidCallback onPressed,
        {bool circled = false, Color? color, String? label}) {
      return SodaRoundIconButton(
        icon: icon,
        size: size,
        filled: circled,
        color: color,
        semanticLabel: label,
        onTap: onPressed,
      );
    }

    return AnimatedContainer(
      duration: _miniDragging
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(
          _miniDx * 0.35, _miniDy.clamp(-48.0, 8.0).toDouble(), 0),
      decoration: BoxDecoration(
        color: context.sodaPalette.mini.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Glass(
        radius: 999,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      // Swipe the mini player: up opens the
                      // player page, left for next, right for
                      // previous; a plain tap still opens it.
                      onVerticalDragStart: (_) => setState(() {
                        _dragDy = 0;
                        _miniDragging = true;
                      }),
                      onVerticalDragUpdate: (details) => setState(() {
                        _dragDy += details.delta.dy;
                        _miniDy = _dragDy;
                      }),
                      onVerticalDragEnd: (details) {
                        if (_dragDy < -28 ||
                            (details.primaryVelocity ?? 0) < -320) {
                          open();
                        }
                        setState(() {
                          _dragDy = 0;
                          _miniDy = 0;
                          _miniDragging = false;
                        });
                      },
                      onVerticalDragCancel: () => setState(() {
                        _dragDy = 0;
                        _miniDy = 0;
                        _miniDragging = false;
                      }),
                      onHorizontalDragStart: (_) => setState(() {
                        _dragDx = 0;
                        _miniDragging = true;
                      }),
                      onHorizontalDragUpdate: (details) => setState(() {
                        _dragDx += details.delta.dx;
                        _miniDx = _dragDx;
                      }),
                      onHorizontalDragEnd: (_) {
                        if (_dragDx < -48) {
                          player.next();
                        } else if (_dragDx > 48) {
                          player.previous();
                        }
                        setState(() {
                          _dragDx = 0;
                          _miniDx = 0;
                          _miniDragging = false;
                        });
                      },
                      onHorizontalDragCancel: () => setState(() {
                        _dragDx = 0;
                        _miniDx = 0;
                        _miniDragging = false;
                      }),
                      child: SodaPressable(
                        radius: 999,
                        onTap: open,
                        semanticLabel: '打开播放页：${song.name}',
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Cover(url: song.cover, size: 34, radius: 10),
                            const SizedBox(width: SodaLayout.sm),
                            if (player.playing) ...[
                              const SodaEqualizer(),
                              const SizedBox(width: SodaLayout.sm),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    song.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -0.2,
                                      height: 1.25,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    player.buffering ? '加载中…' : song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: SodaLayout.xs),
                  control(CupertinoIcons.backward_fill, 15, player.previous,
                      color: scheme.onSurfaceVariant, label: '上一首'),
                  control(
                    player.buffering
                        ? CupertinoIcons.hourglass
                        : player.playing
                            ? CupertinoIcons.pause_fill
                            : CupertinoIcons.play_fill,
                    16,
                    player.toggle,
                    circled: true,
                    label: player.playing ? '暂停' : '播放',
                  ),
                  control(CupertinoIcons.forward_fill, 15, () => player.next(),
                      color: scheme.onSurfaceVariant, label: '下一首'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------- pages ------------------------------------

/// iOS SodaPageHeader: caption-bold tracked eyebrow in accent,
/// largeTitle bold (-0.8), subheadline secondary subtitle.
/// Pages sit at the 20 inset with 8 top spacing, as on iOS.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final String? eyebrow;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 380;
        final titleSize = compact ? 30.0 : 36.0;
        return FadeSlideIn(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 18 : SodaLayout.inset,
              SodaLayout.md,
              compact ? 18 : SodaLayout.inset,
              0,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (eyebrow != null) ...[
                        Text(
                          eyebrow!.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.7,
                            color: context.sodaAccent,
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: titleSize,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.1,
                          height: 1.04,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: Text(
                            subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.42,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: SodaLayout.md),
                  trailing!,
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class RoamPage extends StatefulWidget {
  const RoamPage({
    super.key,
    required this.store,
    required this.player,
    this.isActive = true,
    this.onSearch,
    this.onLibrary,
  });
  final Store store;
  final PlayerCtl player;

  /// Coming back to the tab refreshes the recommendations.
  final bool isActive;
  final VoidCallback? onSearch;
  final VoidCallback? onLibrary;
  @override
  State<RoamPage> createState() => _RoamPageState();
}

class _RoamPageState extends State<RoamPage> {
  List<Song> roamSongs = [];
  bool _loading = true;
  bool _failed = false;

  /// True when the list was seeded by recent / liked listening;
  /// false is the chart fallback and the copy says so.
  bool _seeded = false;
  int _generation = 0;
  Store get store => widget.store;
  PlayerCtl get player => widget.player;
  @override
  void initState() {
    super.initState();
    _loadRoam();
  }

  @override
  void didUpdateWidget(RoamPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Back on the tab: refresh (seeds may have changed while
    // listening elsewhere).
    if (widget.isActive && !oldWidget.isActive) _loadRoam();
  }

  Future<void> _loadRoam() async {
    final ticket = ++_generation;
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final seeds = [...store.recent, ...store.liked];
      final result = store.offline
          ? const RoamResult(songs: [], seeded: false)
          : await ApiExtra.roamSeeded(seeds);
      if (!mounted || ticket != _generation) return;
      setState(() {
        roamSongs = result.songs;
        _seeded = result.seeded;
        _loading = false;
        _failed = result.songs.isEmpty;
      });
    } catch (_) {
      if (!mounted || ticket != _generation) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  // iOS RoamView: inset 20, section spacing 24, top spacing 8.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final hour = DateTime.now().hour;
        final greeting = hour >= 5 && hour < 11
            ? '早上好'
            : hour >= 11 && hour < 14
                ? '中午好'
                : hour >= 14 && hour < 18
                    ? '下午好'
                    : '晚上好';
        final hasHistory = store.recent.isNotEmpty || store.liked.isNotEmpty;
        final continueSong = player.current ??
            (store.recent.isEmpty ? null : store.recent.first);
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            PageHeader(
              eyebrow: 'Soda · Roam',
              title: greeting,
              subtitle: hasHistory ? '从你常听的歌出发，继续往下听。' : '先播几首，Soda 会逐渐整理你的漫游。',
            ),
            const SizedBox(height: SodaLayout.xxl),
            _searchEntry(context),
            if (continueSong != null) ...[
              const SizedBox(height: SodaLayout.xxl),
              _continueCard(context, continueSong),
            ],
            if (store.recent.isNotEmpty) ...[
              const SizedBox(height: SodaLayout.xxl),
              _recentSection(context),
            ],
            const SizedBox(height: SodaLayout.xxl),
            // Discovery only: the Soda entry section lives on the
            // Soda home tab, quick actions and liked songs in the
            // library, so roam no longer stacks all three.
            _recommendationSection(context, hasHistory),
            const SizedBox(height: SodaLayout.xxl),
          ],
        );
      },
    );
  }

  Widget _searchEntry(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Material(
        color: scheme.surface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
          onTap: widget.onSearch,
          child: Container(
            padding: const EdgeInsets.all(SodaLayout.lg),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.07),
                width: 0.5,
              ),
            ),
            child: Row(
              children: [
                Icon(CupertinoIcons.search,
                    size: 18, color: context.sodaAccent),
                const SizedBox(width: SodaLayout.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '想听什么？',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '歌曲、歌手、专辑、歌单',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  CupertinoIcons.arrow_up_right,
                  size: 12,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _continueCard(BuildContext context, Song song) {
    final scheme = Theme.of(context).colorScheme;
    final isCurrent = player.current?.id == song.id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: player.current == null ? '继续播放' : '正在播放',
            subtitle: '接着刚才的音乐',
          ),
          const SizedBox(height: SodaLayout.md),
          Container(
            padding: const EdgeInsets.all(SodaLayout.lg),
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(SodaLayout.heroCoverRadius),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.07),
                width: 0.5,
              ),
            ),
            child: Row(
              children: [
                Cover(url: song.cover, size: 76),
                const SizedBox(width: SodaLayout.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: SodaLayout.xs),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (song.album.isNotEmpty) ...[
                        const SizedBox(height: SodaLayout.xs),
                        Text(
                          song.album,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.75),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: SodaLayout.md),
                Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      if (isCurrent) {
                        player.toggle();
                      } else {
                        player.playQueue(
                            store.recent.isEmpty ? [song] : store.recent,
                            store.recent.indexOf(song).clamp(0, 1 << 30));
                      }
                    },
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: context.sodaAccentGradient,
                        boxShadow: [
                          BoxShadow(
                            color: context.sodaAccent.withValues(alpha: 0.28),
                            blurRadius: 12,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Icon(
                        isCurrent && player.playing
                            ? CupertinoIcons.pause_fill
                            : CupertinoIcons.play_fill,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: SodaLayout.inset),
          child: SectionHeader(title: '最近播放', subtitle: '点封面直接播放'),
        ),
        const SizedBox(height: SodaLayout.md),
        SizedBox(
          height: 118 + SodaLayout.sm + 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
            itemCount: min(store.recent.length, 12),
            separatorBuilder: (_, __) => const SizedBox(width: SodaLayout.md),
            itemBuilder: (context, i) {
              final song = store.recent[i];
              return InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => player.playQueue(store.recent, i),
                child: SizedBox(
                  width: 118,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Cover(url: song.cover, size: 118),
                      const SizedBox(height: SodaLayout.sm),
                      Text(
                        song.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _recommendationSection(BuildContext context, bool hasHistory) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '为你漫游',
            subtitle: store.offline
                ? '离线模式，暂时没有推荐'
                : _loading && roamSongs.isEmpty
                    ? '正在整理推荐…'
                    : _seeded
                        ? '按你最近听和喜欢的歌手推荐'
                        : hasHistory
                            ? '暂时没拿到按口味的推荐，先按热门榜单推荐'
                            : '还没有播放记录，先按热门榜单推荐',
            trailing: SodaChip(
              title: _loading ? '换一批…' : '换一批',
              icon: CupertinoIcons.arrow_2_circlepath,
              selected: true,
              onTap: _loading ? null : _loadRoam,
            ),
          ),
          const SizedBox(height: SodaLayout.md),
          if (_loading && roamSongs.isEmpty) ...[
            const SodaLoadingState(label: '正在整理推荐…'),
          ] else if (roamSongs.isEmpty) ...[
            SodaEmptyState(
              title: store.offline
                  ? '离线模式，暂时没有推荐'
                  : _failed
                      ? '推荐加载失败'
                      : hasHistory
                          ? '暂时没有新推荐'
                          : '先播放几首歌',
              icon: CupertinoIcons.dot_radiowaves_left_right,
              message: store.offline
                  ? '关掉离线模式后回来，这里会继续推荐。'
                  : _failed
                      ? '检查网络后重试。'
                      : hasHistory
                          ? '换一批再试一次。'
                          : '有播放记录后，这里会按你常听的歌手推荐。',
            ),
            SodaChip(
              title: _failed && !store.offline ? '重试' : '去搜索',
              icon: _failed && !store.offline
                  ? CupertinoIcons.arrow_clockwise
                  : CupertinoIcons.search,
              selected: true,
              onTap: _failed && !store.offline
                  ? _loadRoam
                  : (widget.onSearch ?? () {}),
            ),
          ] else ...[
            PlayShuffleActions(songs: roamSongs, player: player),
            const SizedBox(height: SodaLayout.md),
            for (var i = 0; i < min(roamSongs.length, 10); i++) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: SodaLayout.xs),
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.025),
                  borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
                ),
                child: SongRow(
                  outerInset: 0,
                  song: roamSongs[i],
                  playing: player.current?.id == roamSongs[i].id,
                  equalizerPlaying: player.playing,
                  onTap: () => player.playQueue(roamSongs, i),
                ),
              ),
              if (i < min(roamSongs.length, 10) - 1)
                const SizedBox(height: SodaLayout.sm),
            ],
          ],
        ],
      ),
    );
  }
}

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.store,
    required this.player,
    this.isActive = true,
    this.searchFocusNode,
  });
  final Store store;
  final PlayerCtl player;

  /// Lets the shell's Ctrl+K focus the search field itself.
  final FocusNode? searchFocusNode;

  /// Only the visible tab may claim the Android back button;
  /// hidden IndexedStack pages must not swallow it.
  final bool isActive;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final controller = TextEditingController();
  bool searchFocused = false;
  List<Song> results = [];
  SearchBundle? bundle;
  String category = '单曲';
  List<String> hot = [];
  bool hotFailed = false;
  bool loading = false;
  String? error;

  /// Every category failed (network), as opposed to a search
  /// that ran fine and simply found nothing.
  bool searchFailed = false;
  Timer? debounce;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.store.offline) {
      hotFailed = true;
    } else {
      Api.hotSearch().then((v) {
        if (mounted) {
          setState(() {
            hot = v;
            hotFailed = v.isEmpty;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    controller.dispose();
    super.dispose();
  }

  Future<void> runSearch(String keyword) async {
    debounce?.cancel();
    final word = keyword.trim();
    if (widget.store.offline && word.isNotEmpty) {
      setState(() => error = '离线模式，搜索不可用');
      return;
    }
    if (word.isEmpty) {
      generation++;
      setState(() {
        results = [];
        bundle = null;
        error = null;
        searchFailed = false;
        loading = false;
      });
      return;
    }
    final ticket = ++generation;
    setState(() {
      loading = true;
      error = null;
      searchFailed = false;
    });
    try {
      final foundBundle = await ApiExtra.searchAll(word);
      final found = foundBundle.songs;
      if (!mounted || ticket != generation) return;
      Soda30Data.instance
          .recordEvent(SodaEventType.searchPerformed, null, source: word);
      if (found.isNotEmpty) widget.store.addHistory(word);
      final everythingEmpty = found.isEmpty &&
          foundBundle.artists.isEmpty &&
          foundBundle.albums.isEmpty &&
          foundBundle.playlists.isEmpty;
      setState(() {
        results = found;
        bundle = foundBundle;
        loading = false;
        // All four categories failing is a failure, not an
        // empty result; the results area shows 重试 for it.
        searchFailed = foundBundle.allFailed && everythingEmpty;
        if (found.isEmpty && !searchFailed) {
          error = '没有找到，换个关键词试试';
        }
      });
    } catch (_) {
      if (!mounted || ticket != generation) return;
      setState(() {
        loading = false;
        searchFailed = true;
        error = '搜索失败，检查网络后重试';
      });
    }
  }

  // iOS SearchView: page header, system search field, category
  // chips, history chips, ranked hot list, result cards.
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = context.sodaAccent;
    final searched = results.isNotEmpty || bundle != null;
    // Typed text counts too: back must clear a half-typed or
    // still-loading search instead of leaving the app.
    final hasSearch = searched || controller.text.trim().isNotEmpty;
    return PopScope(
      // Android back clears the search first, then the shell's
      // own back handling (tab / exit) takes over.
      canPop: !widget.isActive || !hasSearch,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        controller.clear();
        runSearch('');
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHeader(
            eyebrow: 'Soda · Search',
            title: '搜索',
            subtitle: searched ? '结果按单曲、歌手、专辑和歌单整理。' : '输入歌名或歌手，马上开听。',
          ),
          const SizedBox(height: SodaLayout.md),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
            child: AnimatedContainer(
              duration: SodaMotion.of(context, SodaMotion.fast),
              curve: SodaMotion.enter,
              constraints: const BoxConstraints(minHeight: 48),
              decoration: BoxDecoration(
                color: scheme.surface.withValues(alpha: dark ? 0.10 : 0.72),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: searchFocused
                      ? accent.withValues(alpha: 0.65)
                      : scheme.onSurface.withValues(alpha: 0.08),
                  width: searchFocused ? 1.5 : 0.5,
                ),
                boxShadow: searchFocused
                    ? [
                        BoxShadow(
                          color: context.sodaAccent.withValues(alpha: 0.16),
                          blurRadius: 16,
                          offset: const Offset(0, 5),
                        ),
                      ]
                    : null,
              ),
              child: Focus(
                onFocusChange: (value) => setState(() => searchFocused = value),
                child: TextField(
                  controller: controller,
                  focusNode: widget.searchFocusNode,
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 17),
                  decoration: InputDecoration(
                    hintText: '搜索歌曲、歌手、专辑、歌单',
                    hintStyle: TextStyle(
                      fontSize: 17,
                      color: scheme.onSurfaceVariant,
                    ),
                    prefixIcon: Icon(
                      CupertinoIcons.search,
                      size: 17,
                      color: scheme.onSurfaceVariant,
                    ),
                    suffixIcon: controller.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除搜索',
                            icon: Icon(
                              CupertinoIcons.xmark_circle_fill,
                              size: 17,
                              color: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.7),
                            ),
                            onPressed: () {
                              controller.clear();
                              debounce?.cancel();
                              generation++;
                              setState(() {
                                results = [];
                                bundle = null;
                                error = null;
                                searchFailed = false;
                                loading = false;
                              });
                            },
                          ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                  ),
                  onChanged: (value) {
                    setState(() {});
                    debounce?.cancel();
                    debounce = Timer(
                      const Duration(milliseconds: 450),
                      () => runSearch(value),
                    );
                  },
                  onSubmitted: runSearch,
                ),
              ),
            ),
          ),
          const SizedBox(height: SodaLayout.md),
          Expanded(
            child: loading && results.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SodaEqualizer(),
                        SizedBox(height: SodaLayout.md),
                        Text('搜索中'),
                      ],
                    ),
                  )
                : results.isNotEmpty || bundle != null
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(
                                horizontal: SodaLayout.inset),
                            child: Row(
                              children: [
                                for (final c in ['单曲', '歌手', '专辑', '歌单'])
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        right: SodaLayout.sm),
                                    child: SodaChip(
                                      title: c,
                                      selected: category == c,
                                      onTap: () => setState(() => category = c),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: SodaLayout.sm),
                          Expanded(child: _results(context)),
                        ],
                      )
                    : _discover(context, scheme, accent),
          ),
        ],
      ),
    );
  }

  Widget _results(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (searchFailed) {
      return Column(
        children: [
          const SodaEmptyState(
            title: '搜索失败',
            icon: CupertinoIcons.wifi_exclamationmark,
            message: '单曲、歌手、专辑、歌单都没拿到，检查网络后重试。',
          ),
          SodaChip(
            title: '重试',
            icon: CupertinoIcons.arrow_clockwise,
            selected: true,
            onTap: loading ? null : () => runSearch(controller.text),
          ),
        ],
      );
    }
    switch (category) {
      case '歌手':
        final artists = bundle?.artists ?? <ArtistItem>[];
        if (artists.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到歌手',
            icon: CupertinoIcons.person_circle,
            message: '换个名字或去掉版本后缀再试。',
          );
        }
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            for (final a in artists)
              ResultCard(
                title: a.name,
                subtitle: '歌手',
                cover: a.cover,
                circular: true,
                badge: '歌手',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SodaDetailPage.artist(
                        store: widget.store,
                        player: widget.player,
                        artist: a))),
              ),
          ],
        );
      case '专辑':
        final albums = bundle?.albums ?? <AlbumItem>[];
        if (albums.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到专辑',
            icon: CupertinoIcons.square_stack,
            message: '换个专辑名再试。',
          );
        }
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            for (final a in albums)
              ResultCard(
                title: a.name,
                subtitle: a.artist,
                cover: a.cover,
                badge: '专辑',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SodaDetailPage.album(
                        store: widget.store, player: widget.player, album: a))),
              ),
          ],
        );
      case '歌单':
        final playlists = bundle?.playlists ?? <PlaylistItem>[];
        if (playlists.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到歌单',
            icon: CupertinoIcons.music_note_list,
            message: '换个关键词再试。',
          );
        }
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            for (final a in playlists)
              ResultCard(
                title: a.name,
                subtitle: '${a.count} 首',
                cover: a.cover,
                badge: '歌单',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SodaDetailPage.playlist(
                        store: widget.store, player: widget.player, item: a))),
              ),
          ],
        );
      default:
        if (results.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到歌曲',
            icon: CupertinoIcons.search,
            message: '检查关键词，或去掉 Live、伴奏等后缀。',
          );
        }
        return ListView.builder(
          itemCount: results.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(
                    SodaLayout.inset, SodaLayout.xs, SodaLayout.inset, 0),
                child: Text(
                  loading ? '正在更新结果' : '已显示 ${results.length} 首',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              );
            }
            final song = results[i - 1];
            return SongRow(
              song: song,
              playing: widget.player.current?.id == song.id,
              equalizerPlaying: widget.player.playing,
              liked: widget.store.isLiked(song),
              onLike: () => setState(() => widget.store.toggleLiked(song)),
              onTap: () => widget.player.playQueue(results, i - 1),
            );
          },
        );
    }
  }

  Widget _discover(BuildContext context, ColorScheme scheme, Color accent) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      children: [
        if (error != null)
          SodaEmptyState(
            title: error!,
            icon: CupertinoIcons.search,
            message: '换个关键词试试。',
          ),
        if (widget.store.searchHistory.isNotEmpty) ...[
          SectionHeader(
            title: '搜索历史',
            subtitle: '点词条直接搜索',
            trailing: TextButton(
              onPressed: () => setState(() {
                widget.store.searchHistory = [];
                widget.store.save();
              }),
              child: Text(
                '清空',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ),
          ),
          const SizedBox(height: SodaLayout.md),
          Wrap(
            spacing: SodaLayout.sm,
            runSpacing: SodaLayout.sm,
            children: [
              for (final word in widget.store.searchHistory)
                Container(
                  constraints:
                      const BoxConstraints(minHeight: SodaLayout.touchTarget),
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: scheme.outline, width: 0.5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          controller.text = word;
                          runSearch(word);
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(
                              left: 14, top: 12, bottom: 12),
                          child: Text(
                            word,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 32,
                        height: SodaLayout.touchTarget,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: '删除这条搜索记录',
                          icon: Icon(
                            CupertinoIcons.xmark,
                            size: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                          onPressed: () => setState(() {
                            widget.store.searchHistory.remove(word);
                            widget.store.save();
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: SodaLayout.xxl),
        ],
        if (hot.isNotEmpty) ...[
          const SectionHeader(title: '热门搜索', subtitle: '大家最近在听什么'),
          const SizedBox(height: SodaLayout.sm),
          for (var i = 0; i < min(hot.length, 20); i++)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                controller.text = hot[i];
                runSearch(hot[i]);
              },
              child: Container(
                constraints:
                    const BoxConstraints(minHeight: SodaLayout.touchTarget),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: i < 3 ? accent : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: SodaLayout.md),
                    Expanded(
                      child: Text(
                        hot[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17),
                      ),
                    ),
                    if (i < 3)
                      Icon(CupertinoIcons.flame_fill, size: 12, color: accent),
                  ],
                ),
              ),
            ),
        ] else if (hotFailed && error == null) ...[
          const SectionHeader(title: '热门搜索', subtitle: '暂时加载不了'),
        ] else if (error == null) ...[
          const SectionHeader(title: '热门搜索', subtitle: '正在整理'),
          const SizedBox(height: SodaLayout.md),
          Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: context.sodaAccent),
              ),
              const SizedBox(width: 10),
              Text(
                '加载热门搜索',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
        const SizedBox(height: SodaLayout.xxl),
      ],
    );
  }
}

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  // iOS LibraryView: page header, 2x2 quick-action grid,
  // playlist rows, then the add-music section.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            const PageHeader(
              eyebrow: 'Soda · Library',
              title: '资料库',
              subtitle: '喜欢、歌单、下载和本地音乐都在这里。',
            ),
            const SizedBox(height: SodaLayout.lg),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: QuickAction(
                          title: '我喜欢的音乐',
                          detail: '点亮的歌曲',
                          icon: CupertinoIcons.heart_fill,
                          count: store.liked.length,
                          emphasized: true,
                          onTap: () => _openList(context, '我喜欢的音乐', store.liked,
                              liveSongs: () => store.liked),
                        ),
                      ),
                      const SizedBox(width: SodaLayout.md),
                      Expanded(
                        child: QuickAction(
                          title: '最近播放',
                          detail: '刚刚听过',
                          icon: CupertinoIcons.clock_fill,
                          count: store.recent.length,
                          onTap: () => _openList(context, '最近播放', store.recent,
                              liveSongs: () => store.recent),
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
                          title: '已下载 / 本地',
                          detail: '断网也能听',
                          icon: CupertinoIcons.arrow_down_circle_fill,
                          count: store.downloads.length,
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => DownloadsPage(
                                      store: store, player: player))),
                        ),
                      ),
                      const SizedBox(width: SodaLayout.md),
                      Expanded(
                        child: QuickAction(
                          title: '听歌报告',
                          detail: '你的听歌足迹',
                          icon: CupertinoIcons.chart_bar_fill,
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => ReportPage(
                                      store: store, player: player))),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (store.favoriteArtists.isNotEmpty ||
                store.favoriteAlbums.isNotEmpty ||
                store.favoritePlaylists.isNotEmpty) ...[
              const SizedBox(height: SodaLayout.xxl),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                child: SectionHeader(
                  title: '我的收藏',
                  subtitle:
                      '歌手 ${store.favoriteArtists.length} · 专辑 ${store.favoriteAlbums.length} · 歌单 ${store.favoritePlaylists.length}',
                ),
              ),
              const SizedBox(height: SodaLayout.md),
              SizedBox(
                height: 168,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding:
                      const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                  children: [
                    for (final artist in store.favoriteArtists)
                      _favoriteCard(
                        context,
                        title: artist.name,
                        subtitle: '歌手',
                        cover: artist.cover,
                        circular: true,
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => SodaDetailPage.artist(
                                    store: store,
                                    player: player,
                                    artist: artist))),
                      ),
                    for (final album in store.favoriteAlbums)
                      _favoriteCard(
                        context,
                        title: album.name,
                        subtitle: album.artist.isEmpty ? '专辑' : album.artist,
                        cover: album.cover,
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => SodaDetailPage.album(
                                    store: store,
                                    player: player,
                                    album: album))),
                      ),
                    for (final item in store.favoritePlaylists)
                      _favoriteCard(
                        context,
                        title: item.name,
                        subtitle:
                            item.count > 0 ? '歌单 · ${item.count} 首' : '歌单',
                        cover: item.cover,
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => SodaDetailPage.playlist(
                                    store: store, player: player, item: item))),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: SodaLayout.xxl),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: SectionHeader(
                title: '我的歌单',
                subtitle: store.playlists.isEmpty
                    ? '从这里开始整理'
                    : '共 ${store.playlists.length} 个',
              ),
            ),
            const SizedBox(height: SodaLayout.sm),
            if (store.playlists.isEmpty)
              const SodaEmptyState(
                title: '还没有歌单',
                icon: CupertinoIcons.music_note_list,
                message: '新建一个，或导入现成歌单。',
              ),
            for (final playlist in store.playlists)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _openList(
                      context,
                      playlist.name,
                      playlist.songs,
                      playlist: playlist,
                    ),
                    child: Container(
                      constraints:
                          const BoxConstraints(minHeight: SodaLayout.rowHeight),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 2),
                      child: Row(
                        children: [
                          Cover(
                            url: playlist.songs.isEmpty
                                ? null
                                : playlist.songs.first.cover,
                            size: SodaLayout.trackArtwork,
                          ),
                          const SizedBox(width: SodaLayout.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  playlist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 17),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${playlist.songs.length} 首',
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            CupertinoIcons.chevron_right,
                            size: 13,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.7),
                          ),
                          SizedBox(
                            width: 36,
                            height: SodaLayout.touchTarget,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: '删除歌单',
                              icon: Icon(
                                CupertinoIcons.trash,
                                size: 18,
                                color: scheme.onSurfaceVariant,
                              ),
                              onPressed: () =>
                                  _confirmDelete(context, playlist),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: SodaLayout.xxl),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(title: '添加音乐', subtitle: '新建、导入或添加本地文件'),
                  const SizedBox(height: SodaLayout.md),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _create(context),
                      child: Container(
                        height: 52,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          gradient: context.sodaAccentGradient,
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(CupertinoIcons.plus,
                                size: 17, color: Colors.white),
                            SizedBox(width: 6),
                            Text(
                              '新建歌单',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: SodaLayout.sm),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, SodaLayout.touchTarget),
                            foregroundColor: scheme.onSurface,
                            side: BorderSide(color: scheme.outline, width: 0.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  SodaLayout.controlRadius),
                            ),
                          ),
                          onPressed: () => _import(context),
                          icon: const Icon(CupertinoIcons.link, size: 17),
                          label: const Text('导入歌单'),
                        ),
                      ),
                      const SizedBox(width: SodaLayout.sm),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, SodaLayout.touchTarget),
                            foregroundColor: scheme.onSurface,
                            side: BorderSide(color: scheme.outline, width: 0.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  SodaLayout.controlRadius),
                            ),
                          ),
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => DownloadsPage(
                                      store: store, player: player))),
                          icon: const Icon(CupertinoIcons.folder, size: 17),
                          label: const Text('本地音频'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: SodaLayout.sm),
                  Text(
                    '删除歌单只移除列表，不会删除已下载的本地文件。',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (store.saveError != null)
              Padding(
                padding: const EdgeInsets.all(SodaLayout.inset),
                child: Text(
                  store.saveError!,
                  style: TextStyle(color: context.sodaAccent),
                ),
              ),
            const SizedBox(height: SodaLayout.xxl),
          ],
        );
      },
    );
  }

  void _openList(
    BuildContext context,
    String title,
    List<Song> songs, {
    Playlist? playlist,
    List<Song> Function()? liveSongs,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SongListPage(
          title: title,
          songs: songs,
          store: store,
          player: player,
          playlist: playlist,
          liveSongs: liveSongs,
        ),
      ),
    );
  }

  Widget _favoriteCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required String? cover,
    required VoidCallback onTap,
    bool circular = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: SodaLayout.md),
      child: SodaPressable(
        radius: SodaLayout.cardRadius,
        semanticLabel: '$title，$subtitle',
        onTap: onTap,
        child: SizedBox(
          width: 116,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Cover(url: cover, size: 116, radius: circular ? 999 : 16),
              const SizedBox(height: SodaLayout.sm),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Deleting a playlist always asks first; the downloaded
  /// files themselves are never touched.
  Future<void> _confirmDelete(BuildContext context, Playlist playlist) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除歌单「${playlist.name}」？'),
        content: const Text('只移除这个歌单列表，不会删除已下载的本地文件。删除后不能恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    store.playlists.removeWhere((p) => p.id == playlist.id);
    Soda30Data.instance.recordEvent(SodaEventType.playlistUpdated, null,
        source: 'delete:${playlist.name}');
    await store.save();
    if (context.mounted) toast(context, '已删除歌单「${playlist.name}」');
  }

  Future<void> _create(BuildContext context) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
          decoration: const InputDecoration(hintText: '歌单名'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    sodaDisposeLater(controller);
    if (name == null || name.isEmpty) return;
    store.playlists.add(
      Playlist(id: '${DateTime.now().millisecondsSinceEpoch}', name: name),
    );
    Soda30Data.instance
        .recordEvent(SodaEventType.playlistCreated, null, source: name);
    store.save();
  }

  Future<void> _import(BuildContext context) async {
    final controller = TextEditingController();
    final link = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导入歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 1,
          maxLines: 6,
          decoration: const InputDecoration(hintText: '粘贴歌单链接或歌曲文本'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    sodaDisposeLater(controller);
    if (link == null || link.isEmpty || !context.mounted) return;
    try {
      final playlist = await ApiExtra.importAny(link);
      store.playlists.insert(0, playlist);
      Soda30Data.instance.recordEvent(SodaEventType.playlistCreated, null,
          source: playlist.name);
      await store.save();
      if (context.mounted) {
        toast(context, '已导入「${playlist.name}」${playlist.songs.length} 首');
      }
    } catch (e) {
      if (context.mounted) {
        toast(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }
}

/// Compatibility entry for the Soda 6.0 detail page: every
/// existing caller (library, smart library, search) lands on
/// SodaDetailPage with its hero, search, sort and shelves.
class SongListPage extends StatelessWidget {
  const SongListPage({
    super.key,
    required this.title,
    required this.songs,
    required this.store,
    required this.player,
    this.playlist,
    this.liveSongs,
    this.subtitle = '',
    this.cover,
  });
  final String title;
  final List<Song> songs;
  final Store store;
  final PlayerCtl player;
  final Playlist? playlist;
  final List<Song> Function()? liveSongs;
  final String subtitle;
  final String? cover;

  @override
  Widget build(BuildContext context) {
    if (playlist != null) {
      return SodaDetailPage.localPlaylist(
          store: store, player: player, playlist: playlist!);
    }
    return SodaDetailPage(
      store: store,
      player: player,
      title: title,
      subtitle: subtitle,
      cover: cover,
      kind: SodaDetailKind.collection,
      initialSongs: songs,
      liveSongs: liveSongs,
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  /// iOS starts with 音质 / 播放 / 外观 expanded.
  final expanded = <String>{'音质', '播放', '外观'};

  // iOS SettingsView: inset-grouped form cards, each a
  // disclosure section with a 28pt gradient icon tile, muted
  // accent on controls.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        Widget valueText(String text) => Text(
              text,
              style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant),
            );
        Widget chevron() => Icon(
              CupertinoIcons.chevron_right,
              size: 13,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            );
        DropdownButton<Quality> qualityPicker(
            Quality value, ValueChanged<Quality> onChanged) {
          return DropdownButton<Quality>(
            value: value,
            underline: const SizedBox.shrink(),
            style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant),
            items: [
              for (final q in Quality.values)
                DropdownMenuItem(value: q, child: Text(q.label)),
            ],
            onChanged: (q) {
              if (q != null) onChanged(q);
            },
          );
        }

        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            const PageHeader(
              eyebrow: 'Soda · Settings',
              title: '设置',
              subtitle: '设置、音质、播放、外观和数据都在这里。',
            ),
            const SizedBox(height: SodaLayout.lg),
            SodaTwoColumn(children: [
              _group(context, '音质', CupertinoIcons.waveform, [
                ListTile(
                  title: const Text('播放音质'),
                  subtitle: Text(store.quality.detail),
                  trailing: qualityPicker(store.quality, (q) {
                    store.quality = q;
                    store.save();
                  }),
                ),
                ListTile(
                  title: const Text('下载音质'),
                  trailing: qualityPicker(store.downloadQuality, (q) {
                    store.downloadQuality = q;
                    store.save();
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    '这首歌拿不到所选音质时自动降到能播的档，不会把低档冒充高档。',
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ]),
              _group(context, '播放', CupertinoIcons.play_circle_fill, [
                SwitchListTile(
                  title: const Text('智能音频引擎'),
                  subtitle: const Text('播不了时自动换线路、降音质继续播，卡顿时更快恢复'),
                  value: store.smartAudio,
                  onChanged: (v) {
                    store.smartAudio = v;
                    store.save();
                  },
                ),
                SwitchListTile(
                  title: const Text('音量均衡'),
                  value: store.loudnessNormalize,
                  onChanged: (v) {
                    store.loudnessNormalize = v;
                    player.setVolume(player.volume);
                    store.save();
                  },
                ),
                SwitchListTile(
                  title: const Text('AutoMix'),
                  subtitle: const Text('切歌时淡出淡入衔接，默认关'),
                  value: store.autoMix,
                  onChanged: (v) {
                    store.autoMix = v;
                    store.save();
                  },
                ),
                SwitchListTile(
                  title: const Text('歌词翻译'),
                  value: store.showTranslation,
                  onChanged: (v) {
                    store.showTranslation = v;
                    store.save();
                  },
                ),
                SwitchListTile(
                  title: const Text('歌词罗马音'),
                  value: store.showRomaji,
                  onChanged: (v) {
                    store.showRomaji = v;
                    store.save();
                  },
                ),
                ListTile(
                  title: const Text('睡眠定时'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      valueText(player.sleepEndsAt == null
                          ? (player.sleepAfterSong ? '播完这首停' : '关')
                          : '到点自动暂停'),
                      PopupMenuButton<int>(
                        onSelected: (m) => player.setSleepTimer(
                            m == 0 ? null : m,
                            afterSong: m == -1),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 15, child: Text('15 分钟')),
                          PopupMenuItem(value: 30, child: Text('30 分钟')),
                          PopupMenuItem(value: 60, child: Text('60 分钟')),
                          PopupMenuItem(value: -1, child: Text('播完这首停')),
                          PopupMenuItem(value: 0, child: Text('取消定时')),
                        ],
                      ),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('音效'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [valueText(store.eqPreset), chevron()],
                  ),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => EqPage(store: store, player: player))),
                ),
              ]),
              _group(context, '外观', CupertinoIcons.paintbrush_fill, [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: SodaThemeGrid(store: store),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('播放器样式', style: TextStyle(fontSize: 17)),
                      const SizedBox(height: 10),
                      GridView.count(
                        crossAxisCount: 3,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.05 /
                            MediaQuery.textScalerOf(context)
                                .scale(1)
                                .clamp(1.0, 1.6),
                        children: [
                          for (final v in PlayerStyle.values)
                            InkWell(
                              borderRadius:
                                  BorderRadius.circular(SodaLayout.cardRadius),
                              onTap: () {
                                store.style = v;
                                store.save();
                              },
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                      SodaLayout.cardRadius),
                                  color: store.style == v
                                      ? context.sodaAccentSoft
                                          .withValues(alpha: 0.7)
                                      : scheme.onSurface
                                          .withValues(alpha: 0.04),
                                  border: Border.all(
                                    color: store.style == v
                                        ? context.sodaAccent
                                        : scheme.onSurface
                                            .withValues(alpha: 0.08),
                                    width: store.style == v ? 1.5 : 0.5,
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      height: 44,
                                      margin: const EdgeInsets.symmetric(
                                          horizontal: 10),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(12),
                                        gradient: context.sodaAccentGradient,
                                      ),
                                      child: const Icon(
                                        CupertinoIcons.music_note,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      v.label,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: store.style == v
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('歌词字号', style: TextStyle(fontSize: 17)),
                          const Spacer(),
                          valueText('${(store.lyricScale * 100).round()}%'),
                        ],
                      ),
                      Row(
                        children: [
                          Text('小',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant)),
                          Expanded(
                            child: Slider(
                              value: store.lyricScale,
                              min: 0.8,
                              max: 1.6,
                              divisions: 16,
                              onChanged: (v) {
                                store.lyricScale = v;
                                store.save();
                              },
                            ),
                          ),
                          Text('大',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant)),
                        ],
                      ),
                      Text(
                        '歌词预览这一行',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 20 * store.lyricScale,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ]),
              _group(context, '解析服务',
                  CupertinoIcons.antenna_radiowaves_left_right, [
                ListTile(
                  title: const Text('更新线路配置'),
                  trailing: chevron(),
                  onTap: () async {
                    try {
                      final v = await ApiExtra.updateLineConfig();
                      store.lineConfigVersion = v;
                      store.save();
                      if (context.mounted) toast(context, '线路配置已更新 $v');
                    } catch (_) {
                      if (context.mounted) toast(context, '更新失败，稍后再试');
                    }
                  },
                ),
                ListTile(
                  title: Text('配置版本',
                      style: TextStyle(color: scheme.onSurfaceVariant)),
                  trailing: valueText(store.lineConfigVersion.startsWith('v')
                      ? store.lineConfigVersion
                      : 'v${store.lineConfigVersion}'),
                ),
                ListTile(
                  title: const Text('一键换线'),
                  subtitle: const Text('当前歌播不了时换条线路播'),
                  onTap: () {
                    final c = player.current;
                    if (c != null) {
                      player.playQueue(player.queue, player.index);
                    }
                  },
                ),
              ]),
              _group(context, '通用', CupertinoIcons.gear_alt_fill, [
                ListTile(
                  title: const Text('存储空间'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          StoragePage(store: store, player: player))),
                ),
                ListTile(
                  title: const Text('车载模式'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CarPage(store: store, player: player))),
                ),
                SwitchListTile(
                  title: const Text('离线模式'),
                  subtitle: const Text('断网也能听，只播已下载'),
                  value: store.offline,
                  onChanged: (v) {
                    store.offline = v;
                    store.save();
                  },
                ),
                ListTile(
                  title: const Text('听歌报告'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          ReportPage(store: store, player: player))),
                ),
                ListTile(
                  title: const Text('我喜欢的音乐'),
                  trailing: valueText('${store.liked.length} 首'),
                ),
                ListTile(
                  title: const Text('我的歌单'),
                  trailing: valueText('${store.playlists.length} 个'),
                ),
                ListTile(
                  title: const Text('导出歌单数据'),
                  onTap: () => _exportBackup(context),
                ),
                ListTile(
                  title: const Text('导入歌单数据'),
                  onTap: () => _importBackup(context),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    '导出是完整备份：我喜欢、歌单、最近播放、听歌记录和智能数据，带校验码。导入先校验预览，合并去重，不覆盖现有数据；旧版备份也能导入。',
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ]),
              _group(context, '帮助与隐私', CupertinoIcons.question_circle_fill, [
                ListTile(
                  title: const Text('反馈与诊断'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          DiagnosticsPage(store: store, player: player))),
                ),
                ListTile(
                  title: const Text('帮助与隐私'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => HelpPage(store: store, player: player))),
                ),
              ]),
              _group(context, '关于', CupertinoIcons.info_circle_fill, [
                ListTile(
                  title: const Text('Soda'),
                  trailing: valueText('0.1.1 (build $sodaBuild)'),
                ),
                ListTile(
                  title: const Text('发行人'),
                  trailing: valueText('HAo Studio'),
                ),
                ListTile(
                  title: const Text('官网'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(
                          'lauranthao.github.io/Soda',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 15, color: scheme.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(CupertinoIcons.arrow_up_right,
                          size: 12, color: scheme.onSurfaceVariant),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('检查更新'),
                  onTap: () async {
                    final tag = await ApiExtra.checkUpdate();
                    if (context.mounted) {
                      toast(context, tag == null ? '检查失败，稍后再试' : '最新发行版 $tag');
                    }
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    '无登录，歌单和喜欢都存在本机。',
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ]),
            ]),
            const SizedBox(height: SodaLayout.xxl),
          ],
        );
      },
    );
  }

  /// One backup format everywhere: the enhanced export with
  /// checksum and premium state, same as the backup page.
  Future<void> _exportBackup(BuildContext context) async {
    final data = Backup30.exportJson(store, Soda30Data.instance);
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出完整备份',
      fileName: 'soda-backup.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: Uint8List.fromList(utf8.encode(data)),
    );
    store.markBackupExported();
    if (path == null) {
      await Share.share(data, subject: 'Soda 完整备份');
    } else if (context.mounted) {
      toast(context, '备份已导出，含校验码');
    }
  }

  /// Import goes through the same preview + merge as the
  /// backup page: checksum verified, old v1 files still merge,
  /// premium state (events, dislikes, rules) migrates too.
  Future<void> _importBackup(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final text = await File(path).readAsString();
      final preview = Backup30.preview(text, store);
      if (!preview.ok) {
        if (context.mounted) {
          toast(context,
              preview.problems.isEmpty ? '这份备份有问题' : preview.problems.first);
        }
        return;
      }
      if (!context.mounted) return;
      final confirmed = await _extraConfirm(
        context,
        '合并导入这份备份？',
        '备份版本 v${preview.version}，将新增喜欢 ${preview.newLiked} 首、'
            '新歌单 ${preview.newPlaylists} 个；原有数据不会被覆盖或删除。',
        '合并导入',
      );
      if (!confirmed || !context.mounted) return;
      final summary = Backup30.merge(text, store, Soda30Data.instance);
      toast(context, summary);
    } catch (_) {
      if (context.mounted) toast(context, '这个文件不是 Soda 的备份，导入不了');
    }
  }

  Widget _group(BuildContext context, String title, IconData icon,
      List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    final open = expanded.contains(title);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, 0, SodaLayout.inset, SodaLayout.lg),
      child: SodaSurface(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
          child: Column(
            children: [
              SodaPressable(
                radius: SodaLayout.cardRadius,
                semanticLabel: title,
                selected: open,
                onTap: () => setState(() {
                  if (open) {
                    expanded.remove(title);
                  } else {
                    expanded.add(title);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: SodaLayout.lg, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              context.sodaAccentLight,
                              context.sodaAccentMuted
                            ],
                          ),
                        ),
                        child: Icon(icon, size: 14, color: Colors.white),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      AnimatedRotation(
                        turns: open ? 0.25 : 0,
                        duration: SodaMotion.of(context, SodaMotion.standard),
                        child: Icon(
                          CupertinoIcons.chevron_right,
                          size: 13,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedCrossFade(
                firstChild: const SizedBox(width: double.infinity),
                secondChild: Theme(
                  data: Theme.of(context).copyWith(
                    listTileTheme: ListTileThemeData(
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: SodaLayout.lg),
                      minTileHeight: SodaLayout.touchTarget,
                      titleTextStyle: TextStyle(
                        fontSize: 17,
                        color: scheme.onSurface,
                      ),
                      subtitleTextStyle: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < children.length; i++) ...[
                        Divider(
                          height: 0.5,
                          indent: SodaLayout.lg,
                          color: scheme.onSurface.withValues(alpha: 0.08),
                        ),
                        children[i],
                      ],
                    ],
                  ),
                ),
                crossFadeState:
                    open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                duration: SodaMotion.of(context, SodaMotion.standard),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Playing-queue sheet, shared by the player page and the
/// narrow-window Ctrl+Q shortcut.
void sodaShowQueueSheet(
  BuildContext context, {
  required Store store,
  required PlayerCtl player,
}) {
  // Open scrolled to the playing song, not the queue head.
  final scroll = ScrollController(
    initialScrollOffset: max(0, player.index - 2) * SodaLayout.rowHeight,
  );
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                SodaLayout.inset, 0, SodaLayout.inset, SodaLayout.sm),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('播放队列',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w700)),
                      Text(
                        player.queue.isEmpty
                            ? '队列是空的'
                            : '共 ${player.queue.length} 首 · 长按拖动排序',
                        style: TextStyle(
                          fontSize: 13,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (player.index >= 0 && player.queue.isNotEmpty) ...[
                  SodaChip(
                    title: '定位当前',
                    icon: CupertinoIcons.location_fill,
                    onTap: () {
                      if (!scroll.hasClients) return;
                      final target =
                          (max(0, player.index - 2) * SodaLayout.rowHeight)
                              .clamp(0.0, scroll.position.maxScrollExtent);
                      scroll.animateTo(target,
                          duration: const Duration(milliseconds: 350),
                          curve: Curves.easeOut);
                    },
                  ),
                  const SizedBox(width: SodaLayout.sm),
                ],
              ],
            ),
          ),
          Flexible(
            child: ReorderableListView.builder(
              scrollController: scroll,
              shrinkWrap: true,
              itemCount: player.queue.length,
              // ignore: deprecated_member_use
              onReorder: (a, b) {
                player.moveInQueue(a, b > a ? b - 1 : b);
                setSheet(() {});
              },
              itemBuilder: (context, i) => SongRow(
                key: ValueKey('q$i-${player.queue[i].id}'),
                song: player.queue[i],
                index: i,
                playing: i == player.index,
                equalizerPlaying: player.playing,
                trailing: IconButton(
                    tooltip: '移出队列',
                    icon: const Icon(CupertinoIcons.minus_circle, size: 20),
                    onPressed: () {
                      player.removeFromQueue(i);
                      setSheet(() {});
                    }),
                onTap: () {
                  Navigator.pop(context);
                  player.playQueue(player.queue, i);
                },
              ),
            ),
          ),
        ],
      ),
    ),
  ).whenComplete(scroll.dispose);
}

// ------------------------------ player page --------------------------------

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  bool showLyrics = false;
  double _playerDragDy = 0;
  double _playerDragDx = 0;
  bool _playerDragging = false;
  bool scrubHover = false;
  double? scrubValue;

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void _seekBy(Duration delta) {
    final player = widget.player;
    var target = player.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (player.duration > Duration.zero && target > player.duration) {
      target = player.duration;
    }
    player.seek(target);
  }

  // iOS PlayerView shell metrics: inset 16-24 by width,
  // controls capped at 420, cover radius 12, title3 title,
  // scrubber / transport 82 / volume 32 / utility 50 rhythm.
  // Wide windows use the iOS landscape two-column shape:
  // artwork + quality pill left, title and controls right.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.player, widget.store]),
      builder: (context, _) {
        final player = widget.player;
        final song = player.current;
        if (song == null) {
          return Scaffold(
            body: SodaBackground(
              child: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(SodaLayout.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            color: context.sodaAccentSoft,
                            borderRadius: BorderRadius.circular(28),
                          ),
                          child: Icon(
                            CupertinoIcons.music_note_list,
                            size: 38,
                            color: context.sodaAccent,
                          ),
                        ),
                        const SizedBox(height: SodaLayout.xl),
                        Text(
                          '暂时没有正在播放的歌曲',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: SodaLayout.sm),
                        Text(
                          '从搜索、漫游或资料库选择一首歌，Soda 就会在这里继续播放。',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: SodaLayout.xl),
                        FilledButton.icon(
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(CupertinoIcons.chevron_left),
                          label: const Text('返回 Soda'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return CallbackShortcuts(
          // Windows keyboard for the player: space toggles,
          // arrows seek / set volume, L lyrics, Q queue.
          // Focused sliders and buttons keep
          // their own closer shortcuts first.
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (showLyrics) {
                setState(() => showLyrics = false);
              } else {
                Navigator.pop(context);
              }
            },
            const SingleActivator(LogicalKeyboardKey.space): player.toggle,
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _seekBy(const Duration(seconds: 5)),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _seekBy(const Duration(seconds: -5)),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => player
                .setVolume((player.volume + 0.1).clamp(0.0, 1.0).toDouble()),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => player
                .setVolume((player.volume - 0.1).clamp(0.0, 1.0).toDouble()),
            const SingleActivator(LogicalKeyboardKey.keyL): () =>
                setState(() => showLyrics = !showLyrics),
            const SingleActivator(LogicalKeyboardKey.keyQ): () =>
                _queue(context),
            const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
                player.toggle,
            const SingleActivator(LogicalKeyboardKey.mediaTrackNext): () =>
                player.next(),
            const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious):
                player.previous,
            // The shell's Windows chords keep working here:
            // Ctrl+Q queue, Ctrl+L lyrics, Ctrl+Space play,
            // Ctrl+arrows next/previous and volume.
            const SingleActivator(LogicalKeyboardKey.keyQ, control: true): () =>
                _queue(context),
            const SingleActivator(LogicalKeyboardKey.keyL, control: true): () =>
                setState(() => showLyrics = !showLyrics),
            const SingleActivator(LogicalKeyboardKey.space, control: true):
                player.toggle,
            const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
                () => player.next(),
            const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
                player.previous,
            const SingleActivator(LogicalKeyboardKey.arrowUp, control: true): () =>
                player.setVolume(
                    (player.volume + 0.1).clamp(0.0, 1.0).toDouble()),
            const SingleActivator(LogicalKeyboardKey.arrowDown, control: true):
                () => player.setVolume(
                    (player.volume - 0.1).clamp(0.0, 1.0).toDouble()),
          },
          child: Focus(
            autofocus: true,
            child: PopScope(
              // Android back closes the lyrics layer first,
              // then leaves the player.
              canPop: !showLyrics,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) setState(() => showLyrics = false);
              },
              child: Scaffold(
                body: SodaBackground(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Dynamic background: the playing cover,
                      // blurred and tinted, under the controls.
                      SodaDynamicBackdrop(cover: song.cover, strength: 0.85),
                      SafeArea(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final wide = constraints.maxWidth >= 900 ||
                                (constraints.maxWidth > constraints.maxHeight &&
                                    constraints.maxWidth >= 700);
                            return wide
                                ? _widePage(context, song, constraints)
                                : _portraitPage(context, song, constraints);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _portraitPage(
      BuildContext context, Song song, BoxConstraints constraints) {
    final inset = SodaLayout.insetFor(constraints.maxWidth);
    final width = min(constraints.maxWidth - inset * 2, 960.0);
    final controlsWidth = min(width - 16, 420.0);
    final topPadding =
        (constraints.maxHeight * 0.038).clamp(10.0, 34.0).toDouble();
    final bottomPadding =
        (constraints.maxHeight * 0.02).clamp(8.0, 20.0).toDouble();
    final dragProgress = max(
      showLyrics
          ? 0.0
          : (_playerDragDy / constraints.maxHeight)
              .clamp(0.0, 1.0)
              .toDouble(),
      (_playerDragDx / constraints.maxWidth)
          .clamp(0.0, 1.0)
          .toDouble(),
    );
    return AnimatedContainer(
      duration: _playerDragging
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(
          _playerDragDx, showLyrics ? 0 : _playerDragDy, 0)
        ..scaleByDouble(1 - 0.06 * dragProgress,
            1 - 0.06 * dragProgress, 1, 1),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28 * dragProgress),
        child: Center(
      child: SizedBox(
        width: width,
        child: Padding(
          padding: EdgeInsets.only(top: topPadding, bottom: bottomPadding),
          // Swipe down anywhere on the artwork page closes
          // the player, like Apple Music. With lyrics open
          // the list keeps the vertical drag for scrolling,
          // and the top bar flick still closes.
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragStart: showLyrics
                ? null
                : (_) => setState(() {
                      _playerDragDy = 0;
                      _playerDragging = true;
                    }),
            onVerticalDragUpdate: showLyrics
                ? null
                : (details) => setState(() {
                      _playerDragDy =
                          (_playerDragDy + details.delta.dy)
                              .clamp(0.0, double.infinity)
                              .toDouble();
                    }),
            onVerticalDragEnd: showLyrics
                ? null
                : (details) {
                    if (_playerDragDy > 110 ||
                        (details.primaryVelocity ?? 0) > 700) {
                      Navigator.pop(context);
                    }
                    setState(() {
                      _playerDragDy = 0;
                      _playerDragging = false;
                    });
                  },
            onVerticalDragCancel: showLyrics
                ? null
                : () => setState(() {
                      _playerDragDy = 0;
                      _playerDragging = false;
                    }),
            // Right swipe closes from every style and
            // with lyrics open too, following the finger
            // like the downward drag; the lyric list
            // keeps vertical scrolling for itself.
            onHorizontalDragStart: (_) => setState(() {
              _playerDragDx = 0;
              _playerDragging = true;
            }),
            onHorizontalDragUpdate: (details) => setState(() {
              _playerDragDx =
                  (_playerDragDx + details.delta.dx)
                      .clamp(0.0, double.infinity)
                      .toDouble();
            }),
            onHorizontalDragEnd: (details) {
              if (_playerDragDx > 80 ||
                  (details.primaryVelocity ?? 0) > 700) {
                Navigator.pop(context);
              }
              setState(() {
                _playerDragDx = 0;
                _playerDragging = false;
              });
            },
            onHorizontalDragCancel: () => setState(() {
              _playerDragDx = 0;
              _playerDragging = false;
            }),
            child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragEnd: (details) {
                  // Touch: flick the top bar down to close the player.
                  if ((details.primaryVelocity ?? 0) > 320) {
                    Navigator.pop(context);
                  }
                },
                child: Row(
                  children: [
                    SodaRoundIconButton(
                      icon: CupertinoIcons.chevron_down,
                      size: 22,
                      semanticLabel: '关闭播放页',
                      onTap: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.22),
                      ),
                    ),
                    const Spacer(),
                    const SizedBox(width: SodaLayout.touchTarget),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: SodaMotion.of(context, SodaMotion.standard),
                  switchInCurve: SodaMotion.enter,
                  switchOutCurve: SodaMotion.exit,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.02),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: showLyrics
                      ? Center(
                          // Keyed by style so switching player
                          // style cross-fades the lyric layout
                          // instead of snapping it.
                          key: ValueKey('lyrics-${widget.store.style.name}'),
                          child: SizedBox(
                            width: controlsWidth,
                            child: ClipRect(
                              child: LyricsView(
                                  store: widget.store, player: widget.player),
                            ),
                          ),
                        )
                      : Center(
                          key: const ValueKey('artwork'),
                          child: GestureDetector(
                            onTap: () =>
                                setState(() => showLyrics = !showLyrics),
                            child: LayoutBuilder(
                              builder: (context, box) {
                                final side = min(
                                    width,
                                    box.maxHeight.isFinite
                                        ? box.maxHeight
                                        : width);
                                return _artwork(song, side);
                              },
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Center(
                child: SizedBox(
                  width: controlsWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _titleRow(context, song),
                      const SizedBox(height: 14),
                      _scrubber(context),
                      const SizedBox(height: 24),
                      _transport(context),
                      const SizedBox(height: 36),
                      _volumeRow(context),
                      const SizedBox(height: SodaLayout.xs),
                      _utilityBar(context),
                    ],
                  ),
                ),
              ),
            ],
            ),
          ),
        ),
      ),
      ),
      ),
    );
  }

  Widget _widePage(
      BuildContext context, Song song, BoxConstraints constraints) {
    final side = max(
        120.0, min(constraints.maxHeight - 160, constraints.maxWidth * 0.40));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: side,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: SodaLayout.touchTarget,
                        height: SodaLayout.touchTarget,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: '关闭播放页',
                          onPressed: () => Navigator.pop(context),
                          icon:
                              const Icon(CupertinoIcons.chevron_down, size: 22),
                        ),
                      ),
                    ),
                    const SizedBox(height: SodaLayout.md),
                    GestureDetector(
                      onTap: () => setState(() => showLyrics = !showLyrics),
                      child: _artwork(song, side),
                    ),
                    const SizedBox(height: SodaLayout.md),
                    _qualityButton(context),
                  ],
                ),
              ),
              const SizedBox(width: SodaLayout.xxl),
              Expanded(
                child: Column(
                  children: [
                    _titleRow(context, song),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: SodaMotion.of(context, SodaMotion.standard),
                        switchInCurve: SodaMotion.enter,
                        switchOutCurve: SodaMotion.exit,
                        transitionBuilder: (child, animation) =>
                            FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.02),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: showLyrics
                            ? LyricsView(
                                key: ValueKey(
                                    'lyrics-${widget.store.style.name}'),
                                store: widget.store, player: widget.player)
                            : const SizedBox.expand(
                                key: ValueKey('no-lyrics')),
                      ),
                    ),
                    _scrubber(context),
                    const SizedBox(height: 24),
                    _transport(context),
                    const SizedBox(height: 36),
                    _volumeRow(context),
                    const SizedBox(height: SodaLayout.xs),
                    _utilityBar(context, includeQuality: false),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _artwork(Song song, double side) {
    final playing = widget.player.playing;
    return AnimatedScale(
      // Paused artwork settles back a touch; reduced motion snaps.
      scale: playing ? 1 : 0.955,
      duration: SodaMotion.of(context, SodaMotion.slow),
      curve: SodaMotion.emphasized,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SodaLayout.coverRadius),
          boxShadow: [
            BoxShadow(
              color:
                  context.sodaAccent.withValues(alpha: playing ? 0.28 : 0.12),
              blurRadius: 44,
              offset: const Offset(0, 18),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 24,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Cover(
          url: song.cover,
          size: side,
          radius: SodaLayout.coverRadius,
        ),
      ),
    );
  }

  Widget _titleRow(BuildContext context, Song song) {
    final scheme = Theme.of(context).colorScheme;
    Widget iconButton(IconData icon, VoidCallback onPressed,
        {Color? color, String? label}) {
      return SizedBox(
        width: SodaLayout.touchTarget,
        height: SodaLayout.touchTarget,
        child: IconButton(
          padding: EdgeInsets.zero,
          tooltip: label,
          onPressed: onPressed,
          icon: Icon(icon, size: 20, color: color ?? scheme.onSurface),
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                song.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 2),
              Semantics(
                button: true,
                label: '打开歌手 ${song.artist}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _openArtist(context, song),
                  child: Text(
                    song.album.isEmpty
                        ? song.artist
                        : '${song.artist} · ${song.album}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: SodaLayout.sm),
        iconButton(
            CupertinoIcons.text_badge_plus, () => _addToPlaylist(context, song),
            label: '加入歌单'),
        iconButton(
          widget.store.isLiked(song)
              ? CupertinoIcons.star_fill
              : CupertinoIcons.star,
          () => widget.store.toggleLiked(song),
          label: widget.store.isLiked(song) ? '取消喜欢' : '我喜欢',
        ),
        iconButton(CupertinoIcons.ellipsis, () => _menu(context),
            label: '更多操作'),
      ],
    );
  }

  Widget _scrubber(BuildContext context) {
    final player = widget.player;
    final scheme = Theme.of(context).colorScheme;
    final total = player.duration.inMilliseconds;
    final progress = scrubValue ??
        (total <= 0
            ? 0.0
            : (player.position.inMilliseconds / total).clamp(0.0, 1.0));
    final timeStyle = TextStyle(
      fontSize: 11,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: scheme.onSurfaceVariant,
    );
    return Column(
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => scrubHover = true),
          onExit: (_) => setState(() => scrubHover = false),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: scrubHover ? 9 : 7,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              thumbShape:
                  RoundSliderThumbShape(enabledThumbRadius: scrubHover ? 9 : 7),
              activeTrackColor: scheme.onSurface,
              inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.18),
              thumbColor: scheme.onSurface,
            ),
            child: Slider(
              value: progress,
              onChanged:
                  total <= 0 ? null : (v) => setState(() => scrubValue = v),
              onChangeEnd: total <= 0
                  ? null
                  : (v) {
                      setState(() => scrubValue = null);
                      player.seek(Duration(milliseconds: (v * total).round()));
                    },
            ),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Text(_fmt(player.position), style: timeStyle),
            const Spacer(),
            if (player.error != null)
              Flexible(
                child: Text(
                  player.error!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: context.sodaAccent),
                ),
              ),
            const Spacer(),
            Text('-${_fmt(player.duration - player.position)}',
                style: timeStyle),
          ],
        ),
      ],
    );
  }

  Widget _transport(BuildContext context) {
    final player = widget.player;
    final scheme = Theme.of(context).colorScheme;
    Widget slot(Widget child) =>
        Expanded(child: SizedBox(height: 82, child: child));
    Widget button(IconData icon, double size, VoidCallback onPressed,
        {bool active = false, String? label}) {
      return Center(
        child: SodaPressable(
          radius: 999,
          onTap: onPressed,
          semanticLabel: label,
          selected: active,
          child: AnimatedContainer(
            duration: SodaMotion.of(context, SodaMotion.fast),
            curve: SodaMotion.enter,
            width: SodaLayout.touchTarget + 8,
            height: SodaLayout.touchTarget + 8,
            decoration: active
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.sodaAccent.withValues(alpha: 0.12),
                  )
                : null,
            child: Icon(
              icon,
              size: size,
              color: active ? context.sodaAccent : scheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        slot(button(
          CupertinoIcons.shuffle,
          17,
          () => setState(() => player.shuffle = !player.shuffle),
          active: player.shuffle,
          label: '随机播放',
        )),
        slot(button(CupertinoIcons.backward_fill, 28, player.previous,
            label: '上一首')),
        slot(Center(
          child: SodaPressable(
            radius: 999,
            onTap: player.toggle,
            semanticLabel: player.playing ? '暂停' : '播放',
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: context.sodaAccentGradient,
                boxShadow: [
                  BoxShadow(
                    color: context.sodaAccent.withValues(alpha: 0.38),
                    blurRadius: 22,
                    offset: const Offset(0, 9),
                  ),
                ],
              ),
              child: AnimatedSwitcher(
                duration: SodaMotion.of(context, SodaMotion.fast),
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: Icon(
                  player.buffering
                      ? CupertinoIcons.hourglass
                      : player.playing
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                  key: ValueKey('${player.buffering}-${player.playing}'),
                  size: 30,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        )),
        slot(button(CupertinoIcons.forward_fill, 28, () => player.next(),
            label: '下一首')),
        slot(button(
          player.repeat == RepeatMode.one
              ? CupertinoIcons.repeat_1
              : CupertinoIcons.repeat,
          17,
          () => setState(() {
            player.repeat = switch (player.repeat) {
              RepeatMode.off => RepeatMode.all,
              RepeatMode.all => RepeatMode.one,
              RepeatMode.one => RepeatMode.off,
            };
          }),
          active: player.repeat != RepeatMode.off,
          label: '循环播放',
        )),
      ],
    );
  }

  Widget _volumeRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Icon(CupertinoIcons.speaker_fill,
              size: 13, color: scheme.onSurfaceVariant),
          const SizedBox(width: SodaLayout.md),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                activeTrackColor: scheme.onSurface.withValues(alpha: 0.55),
                inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.15),
                thumbColor: scheme.onSurface,
              ),
              child: Slider(
                value: widget.player.volume.clamp(0.0, 1.0).toDouble(),
                onChanged: (v) => widget.player.setVolume(v),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _utilityBar(BuildContext context, {bool includeQuality = true}) {
    final player = widget.player;
    final scheme = Theme.of(context).colorScheme;
    Widget utility(IconData icon, String tooltip, VoidCallback onPressed,
        {bool selected = false}) {
      return Tooltip(
        message: tooltip,
        child: SodaPressable(
          radius: 999,
          onTap: onPressed,
          semanticLabel: tooltip,
          selected: selected,
          child: AnimatedContainer(
            duration: SodaMotion.of(context, SodaMotion.fast),
            curve: SodaMotion.enter,
            width: SodaLayout.touchTarget,
            height: SodaLayout.touchTarget,
            decoration: selected
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.sodaAccent.withValues(alpha: 0.12),
                  )
                : null,
            child: Icon(
              icon,
              size: 20,
              color: selected ? context.sodaAccent : scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 50,
      child: Row(
        children: [
          if (includeQuality) _qualityButton(context),
          const Spacer(),
          utility(
            player.downloadProgress >= 0
                ? CupertinoIcons.hourglass
                : CupertinoIcons.arrow_down_circle,
            '下载',
            () async {
              try {
                final path = await player.downloadCurrent();
                if (context.mounted && path != null) {
                  toast(context, '已下载到本地');
                }
              } catch (e) {
                if (context.mounted) toast(context, '$e');
              }
            },
          ),
          const SizedBox(width: SodaLayout.xs),
          PopupMenuButton<PlayerStyle>(
            tooltip: '播放器样式',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: SodaLayout.touchTarget,
              minHeight: SodaLayout.touchTarget,
            ),
            initialValue: widget.store.style,
            onSelected: (v) {
              widget.store.style = v;
              widget.store.save();
              setState(() => showLyrics = true);
            },
            itemBuilder: (context) => [
              for (final v in PlayerStyle.values)
                PopupMenuItem(value: v, child: Text(v.label))
            ],
            icon: Icon(CupertinoIcons.square_stack_3d_up,
                size: 20, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: SodaLayout.xs),
          utility(
            CupertinoIcons.chat_bubble_text,
            '评论',
            () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    CommentsPage(store: widget.store, player: player))),
          ),
          const SizedBox(width: SodaLayout.xs),
          utility(CupertinoIcons.list_bullet, '播放列表', () => _queue(context)),
          const SizedBox(width: SodaLayout.xs),
          utility(
            CupertinoIcons.text_quote,
            '歌词',
            () => setState(() => showLyrics = !showLyrics),
            selected: showLyrics,
          ),
        ],
      ),
    );
  }

  Widget _qualityButton(BuildContext context) {
    return PopupMenuButton<Quality>(
      tooltip: '音质',
      initialValue: widget.store.quality,
      onSelected: (q) {
        widget.store.quality = q;
        widget.store.save();
        toast(context, '音质已切换为${q.label}，下一首生效');
      },
      itemBuilder: (context) => [
        for (final q in Quality.values)
          PopupMenuItem(
            value: q,
            child: Row(
              children: [
                Text(q.label),
                const SizedBox(width: 8),
                Text(
                  q.detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (q == widget.store.quality) ...[
                  const Spacer(),
                  Icon(
                    CupertinoIcons.checkmark,
                    size: 16,
                    color: context.sodaAccent,
                  ),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.55),
          border: Border.all(
            color:
                Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.18),
            width: 0.6,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(CupertinoIcons.waveform, size: 11),
            const SizedBox(width: 5),
            Text(
              widget.player.actualQualityLabel,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openArtist(BuildContext context, Song song) async {
    if (widget.store.offline) {
      toast(context, '离线模式，暂时打开不了歌手页');
      return;
    }
    final artist = await ApiExtra.artistByName(song.artist);
    if (!context.mounted) return;
    if (artist == null) {
      toast(context, '没有找到歌手「${song.artist}」');
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SodaDetailPage.artist(
            store: widget.store, player: widget.player, artist: artist)));
  }

  void _queue(BuildContext context) =>
      sodaShowQueueSheet(context, store: widget.store, player: widget.player);

  void _menu(BuildContext context) {
    final song = widget.player.current!;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(CupertinoIcons.heart),
              title: Text(widget.store.isLiked(song) ? '取消喜欢' : '我喜欢'),
              onTap: () {
                widget.store.toggleLiked(song);
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.plus_circle),
              title: const Text('加入歌单'),
              onTap: () {
                Navigator.pop(context);
                _addToPlaylist(context, song);
              },
            ),
            ListTile(
                leading: const Icon(CupertinoIcons.chat_bubble_text),
                title: const Text('歌曲评论'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CommentsPage(
                          store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.photo),
                title: const Text('歌词海报'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => LyricPosterPage(
                          store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.slider_horizontal_3),
                title: const Text('音效'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          EqPage(store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.car_detailed),
                title: const Text('车载模式'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          CarPage(store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.moon_zzz),
                title: const Text('睡眠定时'),
                onTap: () {
                  Navigator.pop(context);
                  _sleep(context);
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.gauge),
                title: const Text('播放速度'),
                onTap: () {
                  Navigator.pop(context);
                  _speed(context);
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.speaker_2),
                title: const Text('音量'),
                onTap: () {
                  Navigator.pop(context);
                  _volume(context);
                }),
            StatefulBuilder(
              builder: (context, setSheet) => SwitchListTile(
                secondary: const Icon(CupertinoIcons.arrow_2_circlepath),
                title: const Text('AutoMix'),
                subtitle: const Text('切歌时淡出淡入衔接'),
                value: widget.store.autoMix,
                onChanged: (v) {
                  widget.store.autoMix = v;
                  widget.store.save();
                  setSheet(() {});
                },
              ),
            ),
            ListTile(
                leading: const Icon(CupertinoIcons.share),
                title: const Text('分享歌曲'),
                onTap: () {
                  Navigator.pop(context);
                  shareSodaPayload(SodaSharePayload.song(song));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.doc_on_clipboard),
                title: const Text('复制歌词'),
                onTap: () {
                  Navigator.pop(context);
                  Clipboard.setData(ClipboardData(
                      text: widget.player.lyricLines
                          .map((l) => l.text)
                          .join('\n')));
                  toast(context, '已复制');
                }),
          ],
        ),
      ),
    );
  }

  void _sleep(BuildContext context) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final m in [15, 30, 60])
                ListTile(
                    title: Text('$m 分钟'),
                    onTap: () {
                      widget.player.setSleepTimer(m);
                      Navigator.pop(context);
                      toast(context, '睡眠定时 $m 分钟');
                    }),
              ListTile(
                  title: const Text('播完这首停'),
                  onTap: () {
                    widget.player.setSleepTimer(null, afterSong: true);
                    Navigator.pop(context);
                  }),
              ListTile(
                  title: const Text('取消定时'),
                  onTap: () {
                    widget.player.setSleepTimer(null);
                    Navigator.pop(context);
                  }),
            ])));
  }

  void _speed(BuildContext context) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final v in [0.75, 1.0, 1.25, 1.5, 2.0])
                ListTile(
                    title: Text('${v}x'),
                    trailing: widget.player.speed == v
                        ? Icon(CupertinoIcons.checkmark,
                            color: context.sodaAccent)
                        : null,
                    onTap: () {
                      widget.player.setSpeed(v);
                      Navigator.pop(context);
                    }),
            ])));
  }

  void _volume(BuildContext context) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => StatefulBuilder(
            builder: (context, setSheet) => SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Row(children: [
                      const Icon(CupertinoIcons.speaker_1),
                      Expanded(
                          child: Slider(
                              value: widget.player.volume,
                              activeColor: context.sodaAccent,
                              onChanged: (v) {
                                widget.player.setVolume(v);
                                setSheet(() {});
                              })),
                      const Icon(CupertinoIcons.speaker_3)
                    ])))));
  }

  void _addToPlaylist(BuildContext context, Song song) {
    if (widget.store.playlists.isEmpty) {
      toast(context, '先去资料库新建一个歌单');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          for (final playlist in widget.store.playlists)
            ListTile(
              title: Text(playlist.name),
              subtitle: Text('${playlist.songs.length} 首'),
              onTap: () {
                if (!playlist.songs.any((s) => s.id == song.id)) {
                  playlist.songs.add(song);
                  Soda30Data.instance.recordEvent(
                      SodaEventType.playlistUpdated, song,
                      source: playlist.name);
                  widget.store.save();
                }
                Navigator.pop(context);
                toast(context, '已加入「${playlist.name}」');
              },
            ),
        ],
      ),
    );
  }
}
