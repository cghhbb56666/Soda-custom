part of 'main.dart';

// ---------------------------------------------------------------------------
// Soda 6.0 (Android + Windows): detail pages and the
// Design language — large hero
// artwork over a cover-tinted wash, pill play/shuffle actions,
// horizontal shelves, quiet metadata capsules — written against
// Soda's own tokens and widgets. Nothing here touches the
// playback engine: songs are handed to PlayerCtl exactly as the
// search and library pages already hand them over.
// ---------------------------------------------------------------------------

enum SodaDetailKind { artist, album, playlist, localPlaylist, collection }

/// Newest release by publish time for the artist page's
/// featured card. Undated albums never win over dated
/// ones; with no dates there is no honest latest.
AlbumItem? soda60LatestAlbum(List<AlbumItem> albums) {
  AlbumItem? best;
  for (final album in albums) {
    final at = album.publishTime ?? 0;
    if (at > 0 && (best == null || at > (best.publishTime ?? 0))) {
      best = album;
    }
  }
  return best;
}

/// "2026年7月3日" for the featured latest-album card.
String? soda60ReleaseDateText(AlbumItem album) {
  final at = album.publishTime ?? 0;
  if (at <= 0) return null;
  final d = DateTime.fromMillisecondsSinceEpoch(at);
  return '${d.year}年${d.month}月${d.day}日';
}

enum SodaSongSort { original, title, artist, duration }

extension SodaSongSortName on SodaSongSort {
  String get label => switch (this) {
        SodaSongSort.original => '默认顺序',
        SodaSongSort.title => '歌名',
        SodaSongSort.artist => '歌手',
        SodaSongSort.duration => '时长',
      };
}

/// In-list search + sort for detail pages. Pure and stable: equal
/// keys keep their original order, and the input list is never
/// mutated, so the underlying playlist order survives sorting.
List<Song> soda60FilterSortSongs(
  List<Song> songs, {
  String query = '',
  SodaSongSort sort = SodaSongSort.original,
}) {
  final q = query.trim().toLowerCase();
  final indexed = <(int, Song)>[
    for (var i = 0; i < songs.length; i++)
      if (q.isEmpty ||
          songs[i].name.toLowerCase().contains(q) ||
          songs[i].artist.toLowerCase().contains(q) ||
          songs[i].album.toLowerCase().contains(q))
        (i, songs[i]),
  ];
  int byText(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
  switch (sort) {
    case SodaSongSort.original:
      break;
    case SodaSongSort.title:
      indexed.sort((a, b) {
        final c = byText(a.$2.name, b.$2.name);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    case SodaSongSort.artist:
      indexed.sort((a, b) {
        final c = byText(a.$2.artist, b.$2.artist);
        if (c != 0) return c;
        final t = byText(a.$2.name, b.$2.name);
        return t != 0 ? t : a.$1.compareTo(b.$1);
      });
    case SodaSongSort.duration:
      indexed.sort((a, b) {
        final c = a.$2.durationMS.compareTo(b.$2.durationMS);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
  }
  return [for (final entry in indexed) entry.$2];
}

/// "12 首 · 约 48 分钟" style total, or just the count when no
/// durations are known.
String soda60SongsMeta(List<Song> songs) {
  final minutes =
      songs.fold<int>(0, (sum, s) => sum + max(s.durationMS, 0)) ~/ 60000;
  if (minutes <= 0) return '${songs.length} 首歌曲';
  if (minutes < 60) return '${songs.length} 首歌曲 · 约 $minutes 分钟';
  final rest = minutes % 60;
  return '${songs.length} 首歌曲 · 约 ${minutes ~/ 60} 小时'
      '${rest == 0 ? '' : ' $rest 分钟'}';
}

/// Albums grouped out of a song list (artist page fallback shelf
/// when the catalog shelf is empty or offline). Each group keeps
/// its songs, so tapping one opens exactly those tracks.
List<SodaShelfItem> soda60AlbumGroups(List<Song> songs) {
  final groups = <String, List<Song>>{};
  final order = <String>[];
  for (final song in songs) {
    final album = song.album.trim();
    if (album.isEmpty) continue;
    final key = '${album.toLowerCase()}|${song.artist.toLowerCase()}';
    if (!groups.containsKey(key)) {
      groups[key] = [];
      order.add(key);
    }
    groups[key]!.add(song);
  }
  return [
    for (final key in order)
      SodaShelfItem(
        title: groups[key]!.first.album,
        subtitle: groups[key]!.first.artist,
        cover: groups[key]!
            .map((s) => s.cover)
            .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null),
        badge: '专辑',
        songs: groups[key],
      ),
  ];
}

/// Splits catalog albums into 专辑 and EP·单曲 by their reported
/// type. Albums with no type data stay with 专辑; when nothing
/// carries a type the EP list is empty and the page shows one
/// unsplit shelf instead of inventing a split.
(List<AlbumItem>, List<AlbumItem>) soda60SplitAlbums(List<AlbumItem> albums) {
  final full = <AlbumItem>[];
  final eps = <AlbumItem>[];
  for (final album in albums) {
    (album.isEpOrSingle ? eps : full).add(album);
  }
  return (full, eps);
}

// ------------------------- dynamic backdrop -------------------------------

/// Average cover colour for the dynamic backdrop, cached per
/// cover URL so swiping back and forth never refetches it.
abstract final class CoverColour {
  static final Map<String, Color> _cache = {};
  static final Map<String, Future<Color?>> _inFlight = {};

  static Color? cached(String? url) => url == null ? null : _cache[url];

  static Future<Color?> of(String? url) {
    if (url == null || url.isEmpty) return Future.value(null);
    final hit = _cache[url];
    if (hit != null) return Future.value(hit);
    // Backdrop and hero can ask for the same cover in the same
    // frame; share one fetch instead of racing duplicates.
    return _inFlight.putIfAbsent(url, () async {
      try {
        return await _load(url);
      } finally {
        _inFlight.remove(url);
      }
    });
  }

  static Future<Color?> _load(String url) async {
    try {
      final Uint8List bytes;
      if (url.startsWith('http')) {
        final response = await http.get(Uri.parse(sodaCoverUrl(url)!), headers: const {
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
        }).timeout(const Duration(seconds: 10));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        bytes = response.bodyBytes;
      } else {
        bytes = await File(url).readAsBytes();
      }
      // Decode straight to 1x1: the codec averages the frame.
      final codec =
          await instantiateImageCodec(bytes, targetWidth: 1, targetHeight: 1);
      final frame = await codec.getNextFrame();
      final data =
          await frame.image.toByteData(format: ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (data == null || data.lengthInBytes < 3) return null;
      final colour = Color.fromARGB(
          255, data.getUint8(0), data.getUint8(1), data.getUint8(2));
      // Bounded: a long browsing session must not keep every
      // cover colour it ever saw.
      if (_cache.length >= 96) _cache.remove(_cache.keys.first);
      _cache[url] = colour;
      return colour;
    } catch (_) {
      return null;
    }
  }
}

/// Cover-tinted backdrop shared by the player and detail heroes:
/// the artwork blurred wide under a theme-aware wash, with the
/// average cover colour (cached by CoverColour) driving the
/// gradient. Reduced motion snaps instead of cross-fading.
class SodaDynamicBackdrop extends StatefulWidget {
  const SodaDynamicBackdrop({
    super.key,
    required this.cover,
    this.dark = false,
    this.strength = 1,
  });

  final String? cover;

  /// Dark wash for immersive surfaces; otherwise the
  /// wash follows the theme so text stays readable in both.
  final bool dark;

  /// 0..1 how strongly the cover colour shows through.
  final double strength;

  @override
  State<SodaDynamicBackdrop> createState() => _SodaDynamicBackdropState();
}

class _SodaDynamicBackdropState extends State<SodaDynamicBackdrop> {
  Color? _colour;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SodaDynamicBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cover != widget.cover) _load();
  }

  Future<void> _load() async {
    final cover = widget.cover;
    final cached = CoverColour.cached(cover);
    if (cached != null) {
      if (mounted && _colour != cached) setState(() => _colour = cached);
      return;
    }
    final colour = await CoverColour.of(cover);
    if (!mounted || colour == null || widget.cover != cover) return;
    setState(() => _colour = colour);
  }

  Widget? _artwork(String cover) {
    if (cover.startsWith('http')) {
      return Image.network(
        sodaCoverUrl(cover)!,
        fit: BoxFit.cover,
        cacheWidth: 320,
        errorBuilder: (_, __, ___) => const SizedBox.expand(),
      );
    }
    final file = File(cover);
    if (!file.existsSync()) return null;
    return Image.file(
      file,
      fit: BoxFit.cover,
      cacheWidth: 320,
      errorBuilder: (_, __, ___) => const SizedBox.expand(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = _colour ?? context.sodaAccent;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 450);
    final cover = widget.cover;
    final artwork = (cover == null || cover.isEmpty) ? null : _artwork(cover);
    final topAlpha = (widget.dark ? 0.85 : 0.42) * widget.strength;
    final midAlpha = (widget.dark ? 0.45 : 0.20) * widget.strength;
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedContainer(
          duration: duration,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                base.withValues(alpha: topAlpha),
                base.withValues(alpha: midAlpha),
                widget.dark
                    ? Colors.black.withValues(alpha: 0.92)
                    : scheme.surface.withValues(alpha: 0.92),
              ],
            ),
          ),
        ),
        if (artwork != null)
          AnimatedSwitcher(
            duration: duration,
            child: ImageFiltered(
              key: ValueKey(cover),
              imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
              child: Opacity(
                opacity: (widget.dark ? 0.5 : 0.34) * widget.strength,
                child: Transform.scale(scale: 1.25, child: artwork),
              ),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              colors: [
                Colors.transparent,
                widget.dark
                    ? const Color(0x73000000)
                    : scheme.surface.withValues(alpha: 0.35),
              ],
              stops: const [0.45, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// One cover on a detail-page shelf. Exactly one payload is
/// set: a catalog album / playlist, a local playlist, or a
/// ready song group (grouped artist tracks).
class SodaShelfItem {
  const SodaShelfItem({
    required this.title,
    required this.subtitle,
    this.cover,
    this.badge = '',
    this.album,
    this.artist,
    this.playlistItem,
    this.localPlaylist,
    this.songs,
  });

  final String title;
  final String subtitle;
  final String? cover;
  final String badge;
  final AlbumItem? album;
  final ArtistItem? artist;
  final PlaylistItem? playlistItem;
  final Playlist? localPlaylist;
  final List<Song>? songs;

  String get key =>
      '${album?.id ?? artist?.id ?? playlistItem?.id ?? localPlaylist?.id ?? title}|$subtitle';
}

/// Opens the detail page for a shelf item.
void soda60OpenShelfItem(
  BuildContext context, {
  required Store store,
  required PlayerCtl player,
  required SodaShelfItem item,
}) {
  final Widget page;
  if (item.album != null) {
    page =
        SodaDetailPage.album(store: store, player: player, album: item.album!);
  } else if (item.artist != null) {
    page = SodaDetailPage.artist(
        store: store, player: player, artist: item.artist!);
  } else if (item.playlistItem != null) {
    page = SodaDetailPage.playlist(
        store: store, player: player, item: item.playlistItem!);
  } else if (item.localPlaylist != null) {
    page = SodaDetailPage.localPlaylist(
        store: store, player: player, playlist: item.localPlaylist!);
  } else {
    page = SodaDetailPage(
      store: store,
      player: player,
      title: item.title,
      subtitle: item.subtitle,
      cover: item.cover,
      kind: SodaDetailKind.collection,
      initialSongs: item.songs ?? const [],
    );
  }
  // Cover-to-detail transition: the selected cover should
  // feel like it turns into the album / artist / playlist page,
  // rather than navigating with an unrelated default slide.
  HapticFeedback.selectionClick();
  Navigator.of(context).push(PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 420),
    reverseTransitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      if (reduceMotion) {
        return FadeTransition(opacity: animation, child: child);
      }
      final eased = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return AnimatedBuilder(
        animation: eased,
        child: child,
        builder: (context, child) {
          final progress = eased.value;
          final matrix = Matrix4.identity()
            ..setEntry(3, 2, 0.0014)
            ..rotateY((1 - progress) * -0.24);
          return Opacity(
            opacity: progress.clamp(0.0, 1.0),
            child: Transform(
              alignment: Alignment.centerLeft,
              transform: matrix,
              child: Transform.scale(
                scale: 0.965 + (0.035 * progress),
                alignment: Alignment.centerLeft,
                child: child,
              ),
            ),
          );
        },
      );
    },
  ));
}

// ------------------------------ detail page -------------------------------

/// Related shelves for a detail page (artist albums, or an
/// album's related albums).
class SodaRelated {
  const SodaRelated({
    this.albums = const [],
    this.playlists = const [],
  });
  final List<AlbumItem> albums;
  final List<PlaylistItem> playlists;
  bool get isEmpty => albums.isEmpty && playlists.isEmpty;
}

/// Soda 6.0 detail page for artists, albums, playlists and
/// local collections: hero artwork over its own cover wash,
/// play-all / shuffle, favourite, in-list search and sort, and
/// the related shelves each kind carries.
class SodaDetailPage extends StatefulWidget {
  const SodaDetailPage({
    super.key,
    required this.store,
    required this.player,
    required this.title,
    this.subtitle = '',
    this.cover,
    this.kind = SodaDetailKind.collection,
    this.initialSongs,
    this.liveSongs,
    this.loadSongs,
    this.artist,
    this.album,
    this.playlistItem,
    this.localPlaylist,
    this.relatedLoader,
  });

  factory SodaDetailPage.artist({
    required Store store,
    required PlayerCtl player,
    required ArtistItem artist,
  }) =>
      SodaDetailPage(
        store: store,
        player: player,
        title: artist.name,
        subtitle: '歌手',
        cover: artist.cover,
        kind: SodaDetailKind.artist,
        artist: artist,
        loadSongs: () => ApiExtra.artistSongs(artist),
        relatedLoader: () async => store.offline
            ? const SodaRelated()
            : SodaRelated(albums: await ApiExtra.artistAlbums(artist)),
      );

  factory SodaDetailPage.album({
    required Store store,
    required PlayerCtl player,
    required AlbumItem album,
  }) =>
      SodaDetailPage(
        store: store,
        player: player,
        title: album.name,
        subtitle: album.artist.isEmpty ? '专辑' : album.artist,
        cover: album.cover,
        kind: SodaDetailKind.album,
        album: album,
        loadSongs: () => ApiExtra.albumSongs(album),
        relatedLoader: () async => store.offline
            ? const SodaRelated()
            : SodaRelated(albums: await ApiExtra.relatedAlbums(album)),
      );

  factory SodaDetailPage.playlist({
    required Store store,
    required PlayerCtl player,
    required PlaylistItem item,
  }) =>
      SodaDetailPage(
        store: store,
        player: player,
        title: item.name,
        subtitle: item.count > 0 ? '歌单 · ${item.count} 首' : '歌单',
        cover: item.cover,
        kind: SodaDetailKind.playlist,
        playlistItem: item,
        loadSongs: () => ApiExtra.playlistSongs(item),
      );

  factory SodaDetailPage.localPlaylist({
    required Store store,
    required PlayerCtl player,
    required Playlist playlist,
  }) =>
      SodaDetailPage(
        store: store,
        player: player,
        title: playlist.name,
        subtitle: '我的歌单',
        cover: playlist.songs
            .map((s) => s.cover)
            .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null),
        kind: SodaDetailKind.localPlaylist,
        localPlaylist: playlist,
        liveSongs: () => playlist.songs,
      );

  final Store store;
  final PlayerCtl player;
  final String title;
  final String subtitle;
  final String? cover;
  final SodaDetailKind kind;
  final List<Song>? initialSongs;

  /// Live list (liked / recent / a local playlist) re-read on
  /// every rebuild, so unliking a row updates the page at once.
  final List<Song> Function()? liveSongs;
  final Future<List<Song>> Function()? loadSongs;
  final ArtistItem? artist;
  final AlbumItem? album;
  final PlaylistItem? playlistItem;
  final Playlist? localPlaylist;
  final Future<SodaRelated> Function()? relatedLoader;

  @override
  State<SodaDetailPage> createState() => _SodaDetailPageState();
}

class _SodaDetailPageState extends State<SodaDetailPage> {
  List<Song> _songs = const [];
  bool _loading = false;
  bool _loadFailed = false;
  int _loadGeneration = 0;
  SodaRelated _related = const SodaRelated();
  ArtistHeroArtwork? _heroArtwork;
  bool _relatedLoading = false;
  final _scrollController = ScrollController();

  /// Scroll offset for the hero parallax, kept out of setState
  /// so scrolling rebuilds only the hero artwork layer.
  final _scrollOffset = ValueNotifier<double>(0);
  // Filter/sort result cache: the page rebuilds on every
  // player notification (position ticks included), and
  // re-filtering + re-sorting the whole list each tick is
  // pure waste when neither the list nor the query moved.
  List<Song>? _visibleCache;
  int _visibleCacheKey = 0;
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';
  bool _showSearch = false;
  SodaSongSort _sort = SodaSongSort.original;
  String _relatedSubtitle = '';

  // Batch download progress (detail hero chip).
  bool _batchRunning = false;
  bool _batchCancel = false;
  int _batchDone = 0;
  int _batchTotal = 0;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  List<Song> get _allSongs => widget.liveSongs?.call() ?? _songs;

  /// Live title: a renamed local playlist shows its new name at
  /// once, everywhere on the page.
  String get _title => widget.localPlaylist?.name ?? widget.title;

  @override
  void initState() {
    super.initState();
    if (widget.initialSongs != null) _songs = widget.initialSongs!;
    if (widget.loadSongs != null) _load();
    if (widget.relatedLoader != null) _loadRelated();
    if (widget.kind == SodaDetailKind.artist) {
      AppleArtistArtwork.fetch(_title).then((art) {
        if (mounted && art != null) {
          setState(() => _heroArtwork = art);
        }
      });
    }
    // No top bar, only the floating icons: the scroll
    // offset feeds the hero parallax and nothing else.
    _scrollController.addListener(() {
      if (_scrollController.hasClients) {
        _scrollOffset.value = _scrollController.offset;
      }
    });
  }

  @override
  void dispose() {
    // Stop a batch download between songs rather than
    // letting it run on with no page to report to.
    _batchCancel = true;
    _scrollController.dispose();
    _scrollOffset.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  List<Song> _visibleSongs(List<Song> all) {
    var key = Object.hash(_query, _sort, all.length);
    for (final song in all) {
      key = Object.hash(key, song.id);
    }
    if (_visibleCache != null && key == _visibleCacheKey) {
      return _visibleCache!;
    }
    final visible = soda60FilterSortSongs(all, query: _query, sort: _sort);
    _visibleCache = visible;
    _visibleCacheKey = key;
    return visible;
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final songs = await widget.loadSongs!();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _songs = songs;
        _loading = false;
        _loadFailed = songs.isEmpty;
      });
      if (widget.kind == SodaDetailKind.playlist && songs.isNotEmpty) {
        _loadRelatedPlaylists(songs);
      }
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _loadRelated() async {
    _relatedLoading = true;
    try {
      final related = await widget.relatedLoader!();
      if (mounted) {
        setState(() {
          _related = related;
          _relatedLoading = false;
        });
      }
    } catch (_) {
      // Shelves are decoration; the song list stands without them.
      if (mounted) setState(() => _relatedLoading = false);
    }
  }

  bool get _isFavorite => switch (widget.kind) {
        SodaDetailKind.artist =>
          widget.artist != null && store.isFavoriteArtist(widget.artist!),
        SodaDetailKind.album =>
          widget.album != null && store.isFavoriteAlbum(widget.album!),
        SodaDetailKind.playlist => widget.playlistItem != null &&
            store.isFavoritePlaylist(widget.playlistItem!),
        _ => false,
      };

  bool get _canFavorite =>
      widget.artist != null ||
      widget.album != null ||
      widget.playlistItem != null;

  void _toggleFavorite() {
    // By payload, not kind: a page built with a kind but no
    // matching item must not crash on the favourite chip.
    final bool now;
    if (widget.artist != null) {
      now = store.toggleFavoriteArtist(widget.artist!);
    } else if (widget.album != null) {
      now = store.toggleFavoriteAlbum(widget.album!);
    } else if (widget.playlistItem != null) {
      now = store.toggleFavoritePlaylist(widget.playlistItem!);
    } else {
      return;
    }
    if (widget.kind == SodaDetailKind.artist) {
      toast(context, now ? '已关注「$_title」' : '已取消关注「$_title」');
    } else {
      toast(context, now ? '已收藏「$_title」' : '已取消收藏「$_title」');
    }
  }

  /// Related playlists for a playlist page, seeded by the
  /// artist who appears most in it (falling back to its name).
  Future<void> _loadRelatedPlaylists(List<Song> songs) async {
    if (store.offline) return;
    final counts = <String, int>{};
    for (final song in songs) {
      final artist = song.artist.split('/').first.trim();
      if (artist.isNotEmpty) counts[artist] = (counts[artist] ?? 0) + 1;
    }
    var topArtist = '';
    var topCount = 0;
    counts.forEach((artist, count) {
      if (count > topCount) {
        topArtist = artist;
        topCount = count;
      }
    });
    try {
      final playlists = await ApiExtra.relatedPlaylists(
        name: _title,
        artist: topArtist,
        excludeId: widget.playlistItem?.id ?? '',
      );
      if (!mounted || playlists.isEmpty) return;
      setState(() {
        _related = SodaRelated(playlists: playlists);
        _relatedSubtitle =
            topArtist.isNotEmpty ? '按歌单里常出现的歌手「$topArtist」和歌单名搜索' : '按歌单名搜索';
      });
    } catch (_) {
      // Shelf is decoration; the song list stands without it.
    }
  }

  /// Share chip for artist / album / playlist pages: the system
  /// share sheet, falling back to the clipboard where sharing
  /// is unavailable.
  Future<void> _share(List<Song> songs) async {
    final payload = switch (widget.kind) {
      SodaDetailKind.artist when widget.artist != null =>
        SodaSharePayload.artist(widget.artist!),
      SodaDetailKind.album when widget.album != null =>
        SodaSharePayload.album(widget.album!),
      SodaDetailKind.playlist when widget.playlistItem != null =>
        SodaSharePayload.playlist(widget.playlistItem!),
      _ => SodaSharePayload.ownPlaylist(_title, songs),
    };
    try {
      await shareSodaPayload(payload);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: payload.text));
      if (mounted) toast(context, '已复制到剪贴板');
    }
  }

  Future<void> _renameLocalPlaylist() async {
    final playlist = widget.localPlaylist;
    if (playlist == null) return;
    final controller = TextEditingController(text: playlist.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名歌单'),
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
            child: const Text('保存'),
          ),
        ],
      ),
    );
    sodaDisposeLater(controller);
    if (name == null || name.isEmpty || name == playlist.name) return;
    setState(() => playlist.name = name);
    Soda30Data.instance.recordEvent(SodaEventType.playlistUpdated, null,
        source: 'rename:$name');
    await store.save();
    if (mounted) toast(context, '已改名为「$name」');
  }

  void _removeFromLocalPlaylist(Song song) {
    final playlist = widget.localPlaylist;
    if (playlist == null) return;
    final at = playlist.songs.indexWhere((s) => identical(s, song));
    if (at < 0) return;
    setState(() => playlist.songs.removeAt(at));
    Soda30Data.instance.recordEvent(SodaEventType.playlistUpdated, song,
        source: 'remove:${playlist.name}');
    store.save();
    toast(context, '已从歌单移除「${song.name}」');
  }

  void _reorderLocalPlaylist(int from, int to) {
    final playlist = widget.localPlaylist;
    if (playlist == null) return;
    // Caller adjusts `to` for the removed item (onReorder semantics).
    setState(() {
      final song = playlist.songs.removeAt(from);
      playlist.songs.insert(to, song);
    });
    Soda30Data.instance.recordEvent(SodaEventType.playlistUpdated, null,
        source: 'reorder:${playlist.name}');
    store.save();
  }

  void _collectAsPlaylist(List<Song> songs) {
    if (songs.isEmpty) return;
    if (store.playlists
        .any((p) => p.name == _title && p.songs.length == songs.length)) {
      toast(context, '已经收藏过了');
      return;
    }
    store.playlists.insert(
      0,
      Playlist(
        id: '${DateTime.now().millisecondsSinceEpoch}',
        name: _title,
        songs: List.of(songs),
      ),
    );
    Soda30Data.instance
        .recordEvent(SodaEventType.playlistCreated, null, source: _title);
    store.save();
    toast(context, '已收藏到我的歌单');
  }

  Future<void> _confirmDeleteLocalPlaylist() async {
    final playlist = widget.localPlaylist;
    if (playlist == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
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
    if (confirmed != true || !mounted) return;
    store.playlists.removeWhere((p) => p.id == playlist.id);
    Soda30Data.instance.recordEvent(SodaEventType.playlistUpdated, null,
        source: 'delete:${playlist.name}');
    // Leave at once; the save lands in the background and the
    // library rebuilds when it notifies.
    unawaited(store.save());
    navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text('已删除歌单「${playlist.name}」'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _downloadAll(List<Song> songs) async {
    if (_batchRunning || songs.isEmpty) return;
    setState(() {
      _batchRunning = true;
      _batchCancel = false;
      _batchDone = 0;
      _batchTotal = songs.length;
    });
    var done = 0;
    var failed = 0;
    for (final song in songs) {
      // Cancel takes effect between songs; the one already
      // downloading finishes rather than leaving a partial file.
      if (_batchCancel) break;
      try {
        await player.downloadSong(song);
        done++;
      } catch (_) {
        failed++;
      }
      if (mounted) setState(() => _batchDone = done + failed);
    }
    final cancelled = _batchCancel;
    if (mounted) {
      setState(() => _batchRunning = false);
      toast(
        context,
        cancelled
            ? '已取消批量下载，已下载 $done 首'
            : failed == 0
                ? '已下载 $done 首'
                : '已下载 $done 首，$failed 首失败',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final all = _allSongs;
        final visible = _visibleSongs(all);
        final filtering = _query.trim().isNotEmpty;
        // Artist pages lead with the hot tracks. The
        // all-songs entry lives inside the hot-singles
        // section, right under the list, and opens the whole
        // catalogue on its own page instead of unfolding
        // hundreds of rows over the shelves below.
        final canToggleAllHot = widget.kind == SodaDetailKind.artist &&
            !filtering &&
            _sort == SodaSongSort.original &&
            visible.length > 10;
        final hotLimit = canToggleAllHot ? 10 : visible.length;
        final shown = visible.take(hotLimit).toList();
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
                _searchFocus.requestFocus(),
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_query.isNotEmpty) {
                _searchController.clear();
                setState(() => _query = '');
              } else {
                Navigator.pop(context);
              }
            },
          },
          child: PopScope(
            // Android back clears an active in-list search first.
            canPop: _query.isEmpty,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              _searchController.clear();
              setState(() => _query = '');
            },
            child: Scaffold(
              body: SodaBackground(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // The hero bleeds edge to edge; everything
                    // below it stays in a readable centred
                    // column on wide windows.
                    final sidePad = max(0.0, (constraints.maxWidth - 920) / 2);
                    SliverPadding centred(Widget sliver) => SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: sidePad),
                          sliver: sliver,
                        );
                    return Stack(
                      children: [
                        CustomScrollView(
                          controller: _scrollController,
                          slivers: [
                            SliverToBoxAdapter(
                                child: _hero(context, all, visible,
                                    filtering: filtering)),
                            // Artist order: hero, latest-album
                            // card, song ranking, then the
                            // album / EP shelves below.
                            if (widget.kind == SodaDetailKind.artist &&
                                !filtering)
                              centred(SliverToBoxAdapter(
                                  child: _latestAlbumCard(context))),
                            if (all.isNotEmpty) ...[
                              if (widget.kind != SodaDetailKind.artist ||
                                  _showSearch ||
                                  filtering)
                                centred(SliverToBoxAdapter(
                                    child: _searchBar(context))),
                              centred(SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      SodaLayout.inset,
                                      SodaLayout.md,
                                      SodaLayout.inset,
                                      SodaLayout.sm),
                                  child: widget.kind ==
                                          SodaDetailKind.artist &&
                                      !filtering
                                      ? _rankingHeader(context, all)
                                      : SectionHeader(
                                    title: switch (widget.kind) {
                                      SodaDetailKind.artist => '歌曲排行',
                                      SodaDetailKind.playlist ||
                                      SodaDetailKind.localPlaylist =>
                                        '歌单歌曲',
                                      _ => '歌曲',
                                    },
                                    subtitle: filtering
                                        ? '找到 ${visible.length} 首，点一首直接播放'
                                        : widget.localPlaylist != null &&
                                                _sort == SodaSongSort.original
                                            ? '共 ${all.length} 首，拖动排序，点移除移出歌单'
                                            : '共 ${all.length} 首，点一首直接播放',
                                  ),
                                ),
                              )),
                              if (shown.isEmpty)
                                centred(const SliverToBoxAdapter(
                                  child: SodaEmptyState(
                                    title: '没有匹配的歌曲',
                                    icon: CupertinoIcons.search,
                                    message: '换个关键词，或清空搜索看全部。',
                                  ),
                                ))
                              else if (widget.localPlaylist != null &&
                                  !filtering &&
                                  _sort == SodaSongSort.original)
                                // Local playlist, plain order: drag to
                                // reorder, remove per row. Filtering or
                                // sorting falls back to the plain list
                                // (remove still works there).
                                centred(SliverReorderableList(
                                  itemCount: shown.length,
                                  // ignore: deprecated_member_use
                                  onReorder: (from, to) =>
                                      _reorderLocalPlaylist(
                                          from, to > from ? to - 1 : to),
                                  itemBuilder: (context, i) => SongRow(
                                    key: ValueKey('local-$i-${shown[i].id}'),
                                    song: shown[i],
                                    index: i,
                                    playing: player.current?.id == shown[i].id,
                                    equalizerPlaying: player.playing,
                                    liked: store.isLiked(shown[i]),
                                    onLike: () => store.toggleLiked(shown[i]),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: '移出歌单',
                                          icon: const Icon(
                                              CupertinoIcons.minus_circle,
                                              size: 20),
                                          onPressed: () =>
                                              _removeFromLocalPlaylist(
                                                  shown[i]),
                                        ),
                                        ReorderableDragStartListener(
                                          index: i,
                                          child: const Padding(
                                            padding: EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 10),
                                            child: Icon(
                                                CupertinoIcons
                                                    .line_horizontal_3,
                                                size: 18),
                                          ),
                                        ),
                                      ],
                                    ),
                                    onTap: () => player.playQueue(visible, i),
                                  ),
                                ))
                              else
                                centred(SliverList.builder(
                                  itemCount: shown.length,
                                  itemBuilder: (context, i) => SongRow(
                                    song: shown[i],
                                    index: widget.kind ==
                                            SodaDetailKind.artist
                                        ? null
                                        : i,
                                    subtitleOverride: widget.kind ==
                                            SodaDetailKind.artist
                                        ? (shown[i].album.isEmpty
                                            ? shown[i].artist
                                            : shown[i].album)
                                        : null,
                                    playing: player.current?.id == shown[i].id,
                                    equalizerPlaying: player.playing,
                                    liked: store.isLiked(shown[i]),
                                    onLike: widget.kind ==
                                            SodaDetailKind.artist
                                        ? null
                                        : () => store.toggleLiked(shown[i]),
                                    trailing: widget.kind ==
                                            SodaDetailKind.artist
                                        ? _rowMenu(context, shown[i])
                                        : widget.localPlaylist == null
                                        ? null
                                        : IconButton(
                                            tooltip: '移出歌单',
                                            icon: const Icon(
                                                CupertinoIcons.minus_circle,
                                                size: 20),
                                            onPressed: () =>
                                                _removeFromLocalPlaylist(
                                                    shown[i]),
                                          ),
                                    onTap: () => player.playQueue(visible, i),
                                  ),
                                )),
                              if (canToggleAllHot)
                                centred(SliverToBoxAdapter(
                                  child: _allSongsEntry(
                                      context, all),
                                )),
                            ] else if (_loading)
                              centred(const SliverToBoxAdapter(
                                child: SodaLoadingState(label: '正在整理歌曲…'),
                              ))
                            else
                              centred(SliverToBoxAdapter(
                                child: Column(
                                  children: [
                                    SodaEmptyState(
                                      title: store.offline &&
                                              widget.loadSongs != null
                                          ? '离线模式，暂时加载不了'
                                          : '还没有歌曲',
                                      icon: CupertinoIcons.music_note,
                                      message: _loadFailed
                                          ? '没有拿到歌曲，检查网络后重试。'
                                          : '收藏或添加歌曲后会出现在这里。',
                                    ),
                                    if (widget.loadSongs != null)
                                      OutlinedButton.icon(
                                        onPressed: _loading ? null : _load,
                                        icon: const Icon(
                                            CupertinoIcons.arrow_clockwise,
                                            size: 16),
                                        label: const Text('重试'),
                                      ),
                                  ],
                                ),
                              )),
                            // Album / EP shelves under the
                            // ranking (the all-songs entry
                            // closes the ranking section).
                            ..._shelves(context, all, sidePad: sidePad),
                            const SliverToBoxAdapter(
                                child: SizedBox(height: SodaLayout.xxxl)),
                          ],
                        ),
                        _floatingBar(context),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Artist info sheet, opened by the hero i button and
  /// closed by the glass X or a swipe down: portrait at
  /// the top melting into a blurred backdrop, then the
  /// name, genre and biography in white, left aligned.
  /// Rows with no real data are omitted.
  void _showArtistInfo(BuildContext context, List<Song> all) {
    final cover = _heroArtwork?.imageUrl ?? widget.cover;
    final genre = _heroArtwork?.genre;
    final bio = _heroArtwork?.bio;
    final albums = _related.albums.length;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        Widget photo({required double height, bool blurred = false}) {
          final Widget image;
          if (cover == null || cover.isEmpty) {
            image = DecoratedBox(
              decoration:
                  BoxDecoration(gradient: context.sodaAccentGradient),
            );
          } else if (cover.startsWith('http')) {
            image = Image.network(
              sodaCoverUrl(cover)!,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              cacheWidth: 1200,
              errorBuilder: (_, __, ___) => DecoratedBox(
                decoration:
                    BoxDecoration(gradient: context.sodaAccentGradient),
              ),
            );
          } else {
            image = Image.file(
              File(cover),
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              cacheWidth: 1200,
              errorBuilder: (_, __, ___) => DecoratedBox(
                decoration:
                    BoxDecoration(gradient: context.sodaAccentGradient),
              ),
            );
          }
          return SizedBox(
            height: height,
            width: double.infinity,
            child: blurred
                ? ImageFiltered(
                    imageFilter:
                        ImageFilter.blur(sigmaX: 60, sigmaY: 60),
                    child: image,
                  )
                : image,
          );
        }

        return FractionallySizedBox(
          heightFactor: 0.94,
          child: ClipRRect(
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(28)),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      photo(height: double.infinity, blurred: true),
                      const ColoredBox(color: Color(0x73000000)),
                    ],
                  ),
                ),
                ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    ShaderMask(
                      shaderCallback: (rect) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0, 0.72, 1],
                        colors: [
                          Colors.black,
                          Colors.black,
                          Colors.transparent
                        ],
                      ).createShader(rect),
                      blendMode: BlendMode.dstIn,
                      child: photo(height: 430),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 48),
                      child: Transform.translate(
                        offset: const Offset(0, -70),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _title,
                              style: const TextStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            if (genre != null && genre.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              const Text(
                                '类型',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: Color(0xA6FFFFFF),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                genre,
                                style: const TextStyle(
                                  fontSize: 17,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                            if (bio != null && bio.isNotEmpty) ...[
                              const SizedBox(height: 30),
                              const Text(
                                '简介',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                bio,
                                style: const TextStyle(
                                  fontSize: 17,
                                  height: 1.55,
                                  color: Color(0xEBFFFFFF),
                                ),
                              ),
                            ] else ...[
                              const SizedBox(height: 22),
                              Text(
                                [
                                  '歌曲 ${all.length} 首',
                                  if (albums > 0) '专辑 $albums 张',
                                ].join(' · '),
                                style: const TextStyle(
                                  fontSize: 17,
                                  color: Color(0xEBFFFFFF),
                                ),
                              ),
                            ],
                            const SizedBox(height: 70),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                Positioned(
                  top: 16,
                  left: 16,
                  child: IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(CupertinoIcons.xmark,
                        size: 20, color: Colors.white),
                    style: IconButton.styleFrom(
                      backgroundColor:
                          Colors.black.withValues(alpha: 0.32),
                      minimumSize: const Size(44, 44),
                      side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.35),
                          width: 0.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Artist hero actions: info, the big white play
  /// circle, favourite star — centred under the name.
  Widget _artistHeroActions(
      BuildContext context, List<Song> all, List<Song> visible,
      {required bool playingHere}) {
    Widget glassCircle(IconData icon, String tooltip, VoidCallback onTap) =>
        IconButton(
          tooltip: tooltip,
          onPressed: onTap,
          icon: Icon(icon, size: 24, color: Colors.white),
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.16),
            minimumSize: const Size(56, 56),
            side: BorderSide(
                color: Colors.white.withValues(alpha: 0.35), width: 0.5),
          ),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        glassCircle(CupertinoIcons.info, '歌手简介',
            () => _showArtistInfo(context, all)),
        const SizedBox(width: 26),
        IconButton(
          key: const ValueKey('soda-artist-hero-play'),
          tooltip: playingHere ? '暂停' : '播放全部',
          onPressed: visible.isEmpty
              ? null
              : () {
                  if (playingHere) {
                    player.toggle();
                  } else {
                    player.shuffle = false;
                    player.playQueue(visible, 0, source: 'detail');
                  }
                },
          icon: Icon(
            playingHere ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
            size: 34,
            color: Colors.black.withValues(alpha: 0.82),
          ),
          style: IconButton.styleFrom(
            backgroundColor: Colors.white,
            minimumSize: const Size(80, 80),
            shadowColor: Colors.black.withValues(alpha: 0.35),
            elevation: 8,
          ),
        ),
        const SizedBox(width: 26),
        if (_canFavorite)
          glassCircle(
            _isFavorite ? CupertinoIcons.star_fill : CupertinoIcons.star,
            _isFavorite ? '取消关注' : '关注歌手',
            _toggleFavorite,
          )
        else
          const SizedBox(width: 56, height: 56),
      ],
    );
  }

  /// Latest release as one wide glass card under the
  /// hero. Only real catalog albums with a publish date
  /// qualify; grouped fallbacks have neither.
  Widget _latestAlbumCard(BuildContext context) {
    final album = soda60LatestAlbum(_related.albums);
    if (album == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final favourite = store.isFavoriteAlbum(album);
    final date = soda60ReleaseDateText(album);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, SodaLayout.lg, SodaLayout.inset, 0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          color: (dark ? Colors.white : Colors.black)
              .withValues(alpha: 0.055),
          border: Border.all(
            color: scheme.onSurface.withValues(alpha: 0.08),
            width: 0.5,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: SodaPressable(
                key: const ValueKey('soda-artist-latest-album'),
                radius: 18,
                semanticLabel: '最新专辑 ${album.name}',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SodaDetailPage.album(
                        store: store, player: player, album: album),
                  ),
                ),
                child: Row(
                  children: [
                    Cover(url: album.cover, size: 92, radius: 12),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (date != null)
                            Text(date,
                                style: TextStyle(
                                    fontSize: 14,
                                    color: scheme.onSurfaceVariant)),
                          const SizedBox(height: 4),
                          Text(
                            album.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                height: 1.3),
                          ),
                          if ((album.trackCount ?? 0) > 0) ...[
                            const SizedBox(height: 4),
                            Text('${album.trackCount} 首歌曲',
                                style: TextStyle(
                                    fontSize: 14,
                                    color: scheme.onSurfaceVariant)),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: favourite ? '取消收藏专辑' : '收藏专辑',
              onPressed: () {
                final now = store.toggleFavoriteAlbum(album);
                toast(context,
                    now ? '已收藏「${album.name}」' : '已取消收藏「${album.name}」');
              },
              icon: Icon(
                  favourite ? CupertinoIcons.checkmark : CupertinoIcons.plus,
                  size: 20),
              style: IconButton.styleFrom(
                backgroundColor:
                    scheme.onSurface.withValues(alpha: 0.08),
                minimumSize: const Size(44, 44),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openAllSongs(BuildContext context, List<Song> all) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SodaDetailPage(
          store: store,
          player: player,
          title: '全部歌曲',
          subtitle: _title,
          cover: widget.cover,
          kind: SodaDetailKind.collection,
          initialSongs: all,
        ),
      ),
    );
  }

  /// "歌曲排行 >" header; tapping opens every song.
  Widget _rankingHeader(BuildContext context, List<Song> all) {
    final scheme = Theme.of(context).colorScheme;
    return SodaPressable(
      key: const ValueKey('soda-artist-ranking-header'),
      radius: 12,
      semanticLabel: '歌曲排行，打开全部歌曲',
      onTap: all.length > 10 ? () => _openAllSongs(context, all) : null,
      child: Row(
        children: [
          const Text(
            '歌曲排行',
            style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5),
          ),
          const SizedBox(width: 6),
          Icon(CupertinoIcons.chevron_right,
              size: 20, color: scheme.onSurfaceVariant),
          const Spacer(),
        ],
      ),
    );
  }

  /// Ellipsis menu closing a ranking row.
  Widget _rowMenu(BuildContext context, Song song) {
    return PopupMenuButton<String>(
      tooltip: '${song.name} 的更多操作',
      icon: const Icon(CupertinoIcons.ellipsis, size: 20),
      onSelected: (v) async {
        if (v == 'like') {
          store.toggleLiked(song);
        } else if (v == 'next') {
          player.playNext([song]);
          toast(context, '已设为下一首播放');
        } else if (v == 'download') {
          final error = await player.downloadSong(song);
          if (context.mounted) {
            toast(context, error == null ? '已下载' : '下载失败');
          }
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
            value: 'like',
            child: Text(store.isLiked(song) ? '取消喜欢' : '我喜欢')),
        const PopupMenuItem(value: 'next', child: Text('下一首播放')),
        const PopupMenuItem(value: 'download', child: Text('下载')),
      ],
    );
  }

  /// All-songs entry inside the hot-singles section: one quiet
  /// full-width pill under the list that opens the whole
  /// catalogue on its own page.
  Widget _allSongsEntry(BuildContext context, List<Song> all) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final label = '全部歌曲 · 共 ${all.length} 首';
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, SodaLayout.md, SodaLayout.inset, SodaLayout.xs),
      child: SodaPressable(
        key: const ValueKey('soda-artist-all-songs-toggle'),
        radius: 999,
        semanticLabel: label,
        onTap: () => _openAllSongs(context, all),
        child: Container(
          constraints:
              const BoxConstraints(minHeight: SodaLayout.touchTarget + 4),
          padding: const EdgeInsets.symmetric(
              horizontal: SodaLayout.lg, vertical: SodaLayout.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: (dark ? Colors.white : Colors.black)
                .withValues(alpha: 0.055),
            border: Border.all(
              color: scheme.onSurface.withValues(alpha: 0.08),
              width: 0.5,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                CupertinoIcons.music_note_list,
                size: 17,
                color: context.sodaAccent,
              ),
              const SizedBox(width: SodaLayout.sm),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: SodaLayout.xs),
              Icon(
                CupertinoIcons.chevron_right,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Floating chrome over the full-bleed hero: a glass back
  /// button always, the title pill once the hero title has
  /// scrolled away, and playlist deletion for local playlists.
  // No top bar: only the floating glass icons over the
  // artwork, at any scroll position.
  Widget _floatingBar(BuildContext context) {
    Widget glassCircle({
      required IconData icon,
      required String tooltip,
      required VoidCallback onPressed,
    }) =>
        IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, size: 20, color: Colors.white),
          style: IconButton.styleFrom(
            backgroundColor: Colors.black.withValues(alpha: 0.32),
            minimumSize: const Size(42, 42),
            side: BorderSide(
                color: Colors.white.withValues(alpha: 0.22), width: 0.5),
          ),
        );
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              BackButton(
                color: Colors.white,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.32),
                  minimumSize: const Size(42, 42),
                  side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.22),
                      width: 0.5),
                ),
              ),
              const Spacer(),
              if (widget.localPlaylist != null)
                glassCircle(
                  icon: CupertinoIcons.trash,
                  tooltip: '删除歌单',
                  onPressed: _confirmDeleteLocalPlaylist,
                )
              else if (widget.kind == SodaDetailKind.artist)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    glassCircle(
                      icon: CupertinoIcons.search,
                      tooltip: _showSearch ? '关闭列表搜索' : '在列表里搜索',
                      onPressed: () => setState(() {
                        _showSearch = !_showSearch;
                        if (!_showSearch) {
                          _query = '';
                          _searchController.clear();
                        }
                      }),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: Colors.black.withValues(alpha: 0.32),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                            width: 0.5),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '分享',
                            onPressed: () => _share(_allSongs),
                            icon: const Icon(CupertinoIcons.share,
                                size: 20, color: Colors.white),
                          ),
                          PopupMenuButton<String>(
                            tooltip: '更多',
                            icon: const Icon(CupertinoIcons.ellipsis,
                                size: 20, color: Colors.white),
                            onSelected: (v) {
                              if (v == 'shuffle') {
                                final songs = _allSongs;
                                if (songs.isEmpty) return;
                                player.shuffle = true;
                                final pick = [...songs]..shuffle();
                                player.playQueue(pick, 0,
                                    source: 'detail');
                              } else if (v == 'download') {
                                _downloadAll(_allSongs);
                              }
                            },
                            itemBuilder: (context) => [
                              const PopupMenuItem(
                                  value: 'shuffle', child: Text('随机播放')),
                              PopupMenuItem(
                                  value: 'download',
                                  child: Text(_batchRunning
                                      ? '下载中 $_batchDone/$_batchTotal'
                                      : '批量下载全部')),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              else
                const SizedBox(width: 42),
            ],
          ),
        ),
      ),
    );
  }

  /// Immersive detail hero: the artwork itself fills the top
  /// of the page edge to edge, title and actions sit on it
  /// over a bottom gradient that melts into the page surface,
  /// and the artwork parallaxes (and stretches on overscroll)
  /// as the list scrolls under it.
  Widget _hero(BuildContext context, List<Song> all, List<Song> visible,
      {bool filtering = false}) {
    final cover = _heroArtwork?.imageUrl ??
        widget.cover ??
        all
            .map((s) => s.cover)
            .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null);
    final playingHere = player.playing &&
        player.current != null &&
        all.any((song) => song.id == player.current!.id);

    Widget metaCapsule(String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: Colors.white.withValues(alpha: 0.18),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.28),
              width: 0.5,
            ),
          ),
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
              color: Colors.white,
            ),
          ),
        );

    Widget chipRow({required bool centered}) => Wrap(
          spacing: SodaLayout.sm,
          runSpacing: SodaLayout.sm,
          alignment: centered ? WrapAlignment.center : WrapAlignment.start,
          children: [
            if (_canFavorite)
              SodaChip(
                title: widget.kind == SodaDetailKind.artist
                    ? (_isFavorite ? '已关注' : '关注')
                    : (_isFavorite ? '已收藏' : '收藏'),
                icon: widget.kind == SodaDetailKind.artist
                    ? (_isFavorite
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.person_add)
                    : (_isFavorite
                        ? CupertinoIcons.heart_fill
                        : CupertinoIcons.heart),
                selected: _isFavorite,
                onTap: _toggleFavorite,
              )
            else if (widget.kind == SodaDetailKind.collection)
              SodaChip(
                title: '收藏',
                icon: CupertinoIcons.heart,
                onTap: all.isEmpty ? null : () => _collectAsPlaylist(all),
              ),
            if (widget.kind != SodaDetailKind.collection)
              SodaChip(
                title: '分享',
                icon: CupertinoIcons.share,
                onTap: () => _share(all),
              ),
            if (widget.localPlaylist != null)
              SodaChip(
                title: '重命名',
                icon: CupertinoIcons.pencil,
                onTap: _renameLocalPlaylist,
              ),
            SodaChip(
              title: _batchRunning ? '下载中 $_batchDone/$_batchTotal' : '批量下载',
              icon: CupertinoIcons.arrow_down_circle,
              selected: _batchRunning,
              onTap:
                  all.isEmpty || _batchRunning ? null : () => _downloadAll(all),
            ),
            if (_batchRunning)
              SodaChip(
                title: '取消下载',
                icon: CupertinoIcons.xmark_circle,
                onTap: () => setState(() => _batchCancel = true),
              ),
            if (widget.localPlaylist != null)
              SodaChip(
                title: '删除歌单',
                icon: CupertinoIcons.trash,
                onTap: _confirmDeleteLocalPlaylist,
              ),
          ],
        );

    Widget artworkLayer(double width, double height) {
      final Widget image;
      if (cover == null || cover.isEmpty) {
        image = DecoratedBox(
          decoration: BoxDecoration(gradient: context.sodaAccentGradient),
          child: Center(
            child: Icon(
              widget.kind == SodaDetailKind.artist
                  ? CupertinoIcons.person_fill
                  : CupertinoIcons.music_note,
              size: 96,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
        );
      } else if (cover.startsWith('http')) {
        image = Image.network(
          sodaCoverUrl(cover)!,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: 1200,
          errorBuilder: (_, __, ___) => DecoratedBox(
            decoration: BoxDecoration(gradient: context.sodaAccentGradient),
          ),
        );
      } else {
        image = Image.file(
          File(cover),
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: 1200,
          errorBuilder: (_, __, ___) => DecoratedBox(
            decoration: BoxDecoration(gradient: context.sodaAccentGradient),
          ),
        );
      }
      return ValueListenableBuilder<double>(
        valueListenable: _scrollOffset,
        builder: (context, offset, child) {
          // Parallax on the way up, stretch on overscroll:
          // the picture stays glued to the top edge either way.
          final stretch = offset < 0 ? 1 + (-offset) / height : 1.0;
          final dy = offset > 0 ? offset * 0.35 : 0.0;
          return Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: stretch,
              alignment: Alignment.topCenter,
              child: child,
            ),
          );
        },
        child: SizedBox(width: width, height: height, child: image),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final wide = width >= 640;
        final height = wide
            ? (width * 0.52).clamp(460.0, 600.0)
            : max(width * 1.18, 500.0);
        final align =
            wide ? CrossAxisAlignment.start : CrossAxisAlignment.center;
        final textAlign = wide ? TextAlign.start : TextAlign.center;
        const shadow = [
          Shadow(
              color: Color(0xA6000000), blurRadius: 12, offset: Offset(0, 2)),
        ];
        return SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Tapping the artwork plays / pauses the collection.
              SodaPressable(
                key: const ValueKey('soda-detail-hero-artwork'),
                radius: 0,
                semanticLabel: playingHere ? '暂停' : '播放全部',
                onTap: visible.isEmpty
                    ? null
                    : () {
                        if (playingHere) {
                          player.toggle();
                        } else {
                          player.shuffle = false;
                          player.playQueue(visible, 0, source: 'detail');
                        }
                      },
                child: ClipRect(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      artworkLayer(width, height),
                      if (_heroArtwork?.videoUrl != null &&
                          !Platform.isWindows &&
                          !MediaQuery.disableAnimationsOf(context))
                        _ArtistMotionVideo(url: _heroArtwork!.videoUrl!),
                    ],
                  ),
                ),
              ),
              // Top shade keeps the floating chrome readable;
              // the bottom gradient carries the title and
              // melts the picture into the page surface.
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.42),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.60),
                        // Melt into the page background itself,
                        // not the card colour: the search bar
                        // below sits on the background, and a
                        // card-coloured band showed as a seam.
                        context.sodaPalette.background,
                      ],
                      stops: const [0, 0.22, 0.45, 0.82, 1],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      wide ? 40 : SodaLayout.inset,
                      0,
                      wide ? 40 : SodaLayout.inset,
                      SodaLayout.xl,
                    ),
                    child: Align(
                      alignment:
                          wide ? Alignment.bottomLeft : Alignment.bottomCenter,
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(maxWidth: wide ? 760 : width),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: align,
                          children: [
                            if (widget.kind != SodaDetailKind.artist &&
                                widget.subtitle.isNotEmpty) ...[
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (widget.kind == SodaDetailKind.artist) ...[
                                    Cover(url: cover, size: 28, radius: 999),
                                    const SizedBox(width: 8),
                                  ],
                                  Flexible(
                                    child: Text(
                                      widget.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: textAlign,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.4,
                                        color: Colors.white,
                                        shadows: shadow,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: SodaLayout.xs),
                            ],
                            Text(
                              _title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: textAlign,
                              style: TextStyle(
                                fontSize: widget.kind ==
                                        SodaDetailKind.artist
                                    ? (wide ? 52 : 40)
                                    : (wide ? 46 : 34),
                                fontWeight: FontWeight.w800,
                                letterSpacing: -1,
                                height: 1.08,
                                color: Colors.white,
                                shadows: shadow,
                              ),
                            ),
                            if (widget.kind !=
                                SodaDetailKind.artist) ...[
                            const SizedBox(height: SodaLayout.md),
                            Wrap(
                              spacing: SodaLayout.sm,
                              runSpacing: SodaLayout.sm,
                              alignment: wide
                                  ? WrapAlignment.start
                                  : WrapAlignment.center,
                              children: [
                                metaCapsule(_loading && all.isEmpty
                                    ? '正在整理…'
                                    : soda60SongsMeta(all)),
                                if (widget.album?.year != null)
                                  metaCapsule('${widget.album!.year} 年'),
                                if (widget.album != null)
                                  metaCapsule(widget.album!.isEpOrSingle
                                      ? 'EP 与单曲'
                                      : '专辑'),
                              ],
                            ),
                            const SizedBox(height: SodaLayout.lg),
                            // Playing acts on the shown (filtered /
                            // sorted) list; the label says so while
                            // a search is on instead of promising
                            // the whole collection.
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 520),
                              child: PlayShuffleActions(
                                  songs: visible,
                                  player: player,
                                  playLabel: filtering ? '播放筛选结果' : '播放全部'),
                            ),
                            const SizedBox(height: SodaLayout.md),
                            chipRow(centered: !wide),
                            ] else ...[
                              const SizedBox(height: SodaLayout.lg),
                              _artistHeroActions(context, all, visible,
                                  playingHere: playingHere),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _searchBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, SodaLayout.sm, SodaLayout.inset, 0),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              onChanged: (v) => setState(() => _query = v),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '在列表里搜索歌名、歌手或专辑',
                prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空搜索',
                        icon: const Icon(CupertinoIcons.xmark_circle_fill,
                            size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                          _searchFocus.requestFocus();
                        },
                      ),
                filled: true,
                fillColor: scheme.surface.withValues(alpha: 0.72),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                      width: 0.5),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                      width: 0.5),
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          const SizedBox(width: SodaLayout.sm),
          PopupMenuButton<SodaSongSort>(
            tooltip: '排序',
            initialValue: _sort,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (context) => [
              for (final sort in SodaSongSort.values)
                PopupMenuItem(
                  value: sort,
                  child: Row(
                    children: [
                      Text(sort.label),
                      if (sort == _sort) ...[
                        const SizedBox(width: 8),
                        Icon(CupertinoIcons.checkmark,
                            size: 15, color: context.sodaAccent),
                      ],
                    ],
                  ),
                ),
            ],
            child: Container(
              constraints:
                  const BoxConstraints(minHeight: SodaLayout.touchTarget),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: scheme.surface.withValues(alpha: 0.9),
                border: Border.all(color: scheme.outline, width: 0.5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.arrow_up_arrow_down, size: 14),
                  const SizedBox(width: 6),
                  Text(_sort.label,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w500)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  SodaShelfItem _albumItem(AlbumItem album) => SodaShelfItem(
        title: album.name,
        subtitle: [
          if (album.artist.isNotEmpty) album.artist,
          if (album.year != null) '${album.year}',
        ].join(' · '),
        cover: album.cover,
        badge: album.isEpOrSingle ? 'EP 与单曲' : '专辑',
        album: album,
      );

  List<Widget> _shelves(BuildContext context, List<Song> all,
      {double sidePad = 0}) {
    final shelves = <Widget>[];
    if (widget.kind == SodaDetailKind.artist) {
      if (_related.albums.isNotEmpty) {
        // Split EP·单曲 out only when the catalog actually
        // reported types; otherwise one honest 专辑 shelf.
        final (full, eps) = soda60SplitAlbums(_related.albums);
        final untyped = full.where((a) => a.type == null).length;
        if (full.isNotEmpty) {
          final items = [for (final album in full) _albumItem(album)];
          shelves.add(_shelf(
            context,
            title: '专辑',
            subtitle: eps.isEmpty
                ? '横着滑，点一张打开'
                : untyped > 0
                    ? '含未标注类型的专辑，横着滑点一张打开'
                    : '横着滑，点一张打开',
            itemCount: items.length,
            itemBuilder: (context, i) => _albumCard(context, items[i]),
          ));
        }
        if (eps.isNotEmpty) {
          final items = [for (final album in eps) _albumItem(album)];
          shelves.add(_shelf(
            context,
            title: 'EP 与单曲',
            subtitle: '横着滑，点一张打开',
            itemCount: items.length,
            itemBuilder: (context, i) => _albumCard(context, items[i]),
          ));
        }
      } else if (!_relatedLoading) {
        // Only once the catalog shelf has settled empty:
        // showing the grouped fallback first and swapping
        // it out when related albums land made the shelf
        // flicker and the scroll position jump.
        final albumItems = soda60AlbumGroups(all);
        if (albumItems.isNotEmpty) {
          shelves.add(_shelf(
            context,
            title: '专辑',
            subtitle: '按歌曲排行里的专辑整理，横着滑点一张打开',
            itemCount: albumItems.length,
            itemBuilder: (context, i) => _albumCard(context, albumItems[i]),
          ));
        }
      }
    }
    if (widget.kind == SodaDetailKind.album && _related.albums.isNotEmpty) {
      shelves.add(_shelf(
        context,
        title: '相关专辑',
        subtitle: '同一歌手的其他专辑',
        itemCount: _related.albums.length,
        itemBuilder: (context, i) =>
            _albumCard(context, _albumItem(_related.albums[i])),
      ));
    }
    if (widget.kind == SodaDetailKind.playlist &&
        _related.playlists.isNotEmpty) {
      shelves.add(_shelf(
        context,
        title: '相关歌单',
        subtitle: _relatedSubtitle,
        itemCount: _related.playlists.length,
        itemBuilder: (context, i) {
          final item = _related.playlists[i];
          return _albumCard(
            context,
            SodaShelfItem(
              title: item.name,
              subtitle: item.count > 0 ? '歌单 · ${item.count} 首' : '歌单',
              cover: item.cover,
              badge: '歌单',
              playlistItem: item,
            ),
          );
        },
      ));
    }
    if (sidePad <= 0) return shelves;
    return [
      for (final shelf in shelves)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: sidePad),
          sliver: shelf,
        ),
    ];
  }

  Widget _shelf(
    BuildContext context, {
    required String title,
    required String subtitle,
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
    double height = 196,
  }) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(top: SodaLayout.xxl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: SectionHeader(title: title, subtitle: subtitle),
            ),
            const SizedBox(height: SodaLayout.md),
            SizedBox(
              // Card text grows with the system text scale;
              // a fixed shelf height clipped it.
              height: height +
                  (MediaQuery.textScalerOf(context).scale(14) - 14)
                          .clamp(0, 28) *
                      2,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                itemCount: itemCount,
                itemBuilder: itemBuilder,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _albumCard(BuildContext context, SodaShelfItem item) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: SodaLayout.md),
      child: SodaPressable(
        radius: SodaLayout.cardRadius,
        semanticLabel: '${item.title}，${item.subtitle}',
        onTap: () => soda60OpenShelfItem(context,
            store: store, player: player, item: item),
        child: SizedBox(
          width: 136,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Cover(url: item.cover, size: 136, radius: 18),
              const SizedBox(height: 10),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    height: 1.3),
              ),
              const SizedBox(height: 3),
              Text(
                item.subtitle.isEmpty ? '专辑' : item.subtitle,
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

}


/// Silent looping motion artwork over the still hero.
/// Android only in practice: Windows has no video plugin
/// registered, so the caller keeps the still there.
class _ArtistMotionVideo extends StatefulWidget {
  const _ArtistMotionVideo({required this.url});
  final String url;
  @override
  State<_ArtistMotionVideo> createState() => _ArtistMotionVideoState();
}

class _ArtistMotionVideoState extends State<_ArtistMotionVideo> {
  VideoPlayerController? _controller;

  @override
  void initState() {
    super.initState();
    final controller =
        VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _controller = controller;
    controller.initialize().then((_) async {
      if (!mounted) return;
      await controller.setVolume(0);
      await controller.setLooping(true);
      await controller.play();
      if (mounted) setState(() {});
    }).catchError((_) {
      // Stream failed: the still underneath stays.
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: controller.value.size.width,
        height: controller.value.size.height,
        child: VideoPlayer(controller),
      ),
    );
  }
}
