part of 'main.dart';

// ---------------------------------------------------------------------------
// Soda 6.0 (Android + Windows): Coda-style detail pages and the
// music-library Cover Flow. Design language only — large hero
// artwork over a cover-tinted wash, pill play/shuffle actions,
// horizontal shelves, quiet metadata capsules — written against
// Soda's own tokens and widgets. Nothing here touches the
// playback engine: songs are handed to PlayerCtl exactly as the
// search and library pages already hand them over.
// ---------------------------------------------------------------------------

enum SodaDetailKind { artist, album, playlist, localPlaylist, collection }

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
List<CoverFlowLibraryItem> soda60AlbumGroups(List<Song> songs) {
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
      CoverFlowLibraryItem(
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

/// Cover-tinted backdrop shared by the player and detail heroes:
/// the artwork blurred wide under a theme-aware wash, with the
/// average cover colour (cached by CoverFlowColour) driving the
/// gradient. Reduced motion snaps instead of cross-fading.
class SodaDynamicBackdrop extends StatefulWidget {
  const SodaDynamicBackdrop({
    super.key,
    required this.cover,
    this.dark = false,
    this.strength = 1,
  });

  final String? cover;

  /// Dark wash for the full-screen Cover Flow; otherwise the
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
    final cached = CoverFlowColour.cached(cover);
    if (cached != null) {
      if (mounted && _colour != cached) setState(() => _colour = cached);
      return;
    }
    final colour = await CoverFlowColour.of(cover);
    if (!mounted || colour == null || widget.cover != cover) return;
    setState(() => _colour = colour);
  }

  Widget? _artwork(String cover) {
    if (cover.startsWith('http')) {
      return Image.network(
        cover,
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

// ----------------------- cover flow library mode --------------------------

enum CoverFlowMode { queue, library }

enum CoverFlowLibraryCategory { albums, artists, playlists, recent, smart }

extension CoverFlowLibraryCategoryName on CoverFlowLibraryCategory {
  String get label => switch (this) {
        CoverFlowLibraryCategory.albums => '收藏专辑',
        CoverFlowLibraryCategory.artists => '关注歌手',
        CoverFlowLibraryCategory.playlists => '收藏歌单',
        CoverFlowLibraryCategory.recent => '最近',
        CoverFlowLibraryCategory.smart => '智能歌单',
      };

  String get emptyTitle => switch (this) {
        CoverFlowLibraryCategory.albums => '还没有收藏专辑',
        CoverFlowLibraryCategory.artists => '还没有关注歌手',
        CoverFlowLibraryCategory.playlists => '还没有歌单',
        CoverFlowLibraryCategory.recent => '还没有最近播放',
        CoverFlowLibraryCategory.smart => '还没有智能歌单',
      };

  String get emptyMessage => switch (this) {
        CoverFlowLibraryCategory.albums => '搜一张专辑，打开详情点「收藏」，它就会出现在这里。',
        CoverFlowLibraryCategory.artists => '搜一位歌手，打开详情点「关注」，它就会出现在这里。',
        CoverFlowLibraryCategory.playlists => '新建或收藏一个歌单，它就会出现在这里。',
        CoverFlowLibraryCategory.recent => '播放几首歌，最近听过的专辑会出现在这里。',
        CoverFlowLibraryCategory.smart => '在智能资料库里按规则建一个智能歌单，它就会出现在这里。',
      };
}

/// One cover in the library Cover Flow (also reused for the
/// artist page album shelf). Exactly one payload is set: a
/// catalog album / playlist, a local playlist, or a ready song
/// group (recent albums, grouped artist tracks).
class CoverFlowLibraryItem {
  const CoverFlowLibraryItem({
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

/// Library Cover Flow contents per category, straight from the
/// store — favourites the user actually saved, their own
/// playlists, and recent listening grouped by album.
List<CoverFlowLibraryItem> soda60LibraryItems(
  Store store,
  CoverFlowLibraryCategory category,
) {
  switch (category) {
    case CoverFlowLibraryCategory.albums:
      return [
        for (final album in store.favoriteAlbums)
          CoverFlowLibraryItem(
            title: album.name,
            subtitle: album.artist.isEmpty ? '专辑' : album.artist,
            cover: album.cover,
            badge: '专辑',
            album: album,
          ),
      ];
    case CoverFlowLibraryCategory.artists:
      return [
        for (final artist in store.favoriteArtists)
          CoverFlowLibraryItem(
            title: artist.name,
            subtitle: '已关注的歌手',
            cover: artist.cover,
            badge: '歌手',
            artist: artist,
          ),
      ];
    case CoverFlowLibraryCategory.playlists:
      return [
        for (final item in store.favoritePlaylists)
          CoverFlowLibraryItem(
            title: item.name,
            subtitle: item.count > 0 ? '收藏歌单 · ${item.count} 首' : '收藏歌单',
            cover: item.cover,
            badge: '歌单',
            playlistItem: item,
          ),
        for (final playlist in store.playlists)
          CoverFlowLibraryItem(
            title: playlist.name,
            subtitle: '我的歌单 · ${playlist.songs.length} 首',
            cover: playlist.songs.map((s) => s.cover).firstWhere(
                (c) => c != null && c.isNotEmpty,
                orElse: () => null),
            badge: '歌单',
            localPlaylist: playlist,
            songs: playlist.songs,
          ),
      ];
    case CoverFlowLibraryCategory.recent:
      final groups = <String, List<Song>>{};
      final order = <String>[];
      for (final song in store.recent) {
        final title = song.album.trim().isEmpty ? song.name : song.album;
        final key = '${title.toLowerCase()}|${song.artist.toLowerCase()}';
        if (!groups.containsKey(key)) {
          groups[key] = [];
          order.add(key);
        }
        groups[key]!.add(song);
      }
      return [
        for (final key in order)
          CoverFlowLibraryItem(
            title: groups[key]!.first.album.trim().isEmpty
                ? groups[key]!.first.name
                : groups[key]!.first.album,
            subtitle:
                '${groups[key]!.first.artist} · 最近听过 ${groups[key]!.length} 首',
            cover: groups[key]!.map((s) => s.cover).firstWhere(
                (c) => c != null && c.isNotEmpty,
                orElse: () => null),
            badge: '最近',
            songs: groups[key],
          ),
      ];
    case CoverFlowLibraryCategory.smart:
      // Smart classification: rule playlists evaluated live
      // against the library, same as the smart library page.
      return [
        for (final rule in Soda30Data.instance.smartRules)
          () {
            final songs = SmartLibraryEngine.evaluateRule(rule, store);
            return CoverFlowLibraryItem(
              title: rule.name,
              subtitle: '${rule.summary} · ${songs.length} 首',
              cover: songs
                  .map((song) => song.cover)
                  .firstWhere((c) => c != null && c.isNotEmpty,
                      orElse: () => null),
              badge: '智能歌单',
              songs: songs,
            );
          }(),
      ];
  }
}

/// Opens the detail page for a library Cover Flow item.
void soda60OpenLibraryItem(
  BuildContext context, {
  required Store store,
  required PlayerCtl player,
  required CoverFlowLibraryItem item,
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
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

/// Loads a library item's songs for "play all" without opening
/// its detail page first.
Future<List<Song>> soda60LibraryItemSongs(CoverFlowLibraryItem item) async {
  if (item.songs != null) return item.songs!;
  if (item.album != null) return ApiExtra.albumSongs(item.album!);
  if (item.artist != null) return ApiExtra.artistSongs(item.artist!);
  if (item.playlistItem != null) {
    return ApiExtra.playlistSongs(item.playlistItem!);
  }
  return const [];
}

// ------------------------------ detail page -------------------------------

/// Related shelves for a detail page (artist albums + similar
/// artists, or an album's related albums).
class SodaRelated {
  const SodaRelated({
    this.albums = const [],
    this.artists = const [],
    this.playlists = const [],
  });
  final List<AlbumItem> albums;
  final List<ArtistItem> artists;
  final List<PlaylistItem> playlists;
  bool get isEmpty => albums.isEmpty && artists.isEmpty && playlists.isEmpty;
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
        relatedLoader: () async {
          if (store.offline) return const SodaRelated();
          final parts = await Future.wait([
            ApiExtra.artistAlbums(artist),
            ApiExtra.similarArtists(artist),
          ]);
          return SodaRelated(
            albums: parts[0] as List<AlbumItem>,
            artists: parts[1] as List<ArtistItem>,
          );
        },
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
  SodaRelated _related = const SodaRelated();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';
  SodaSongSort _sort = SodaSongSort.original;
  bool _showAllHot = false;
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
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final songs = await widget.loadSongs!();
      if (!mounted) return;
      setState(() {
        _songs = songs;
        _loading = false;
        _loadFailed = songs.isEmpty;
      });
      if (widget.kind == SodaDetailKind.playlist && songs.isNotEmpty) {
        _loadRelatedPlaylists(songs);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _loadRelated() async {
    try {
      final related = await widget.relatedLoader!();
      if (mounted) setState(() => _related = related);
    } catch (_) {
      // Shelves are decoration; the song list stands without them.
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
    final now = switch (widget.kind) {
      SodaDetailKind.artist => store.toggleFavoriteArtist(widget.artist!),
      SodaDetailKind.album => store.toggleFavoriteAlbum(widget.album!),
      SodaDetailKind.playlist =>
        store.toggleFavoritePlaylist(widget.playlistItem!),
      _ => false,
    };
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
    final text = switch (widget.kind) {
      SodaDetailKind.artist => '歌手「$_title」· Soda',
      SodaDetailKind.album =>
        '专辑「$_title」${widget.album!.artist.isEmpty ? '' : ' - ${widget.album!.artist}'} · Soda',
      _ => '歌单「$_title」· ${songs.length} 首 · Soda',
    };
    try {
      await Share.share(text);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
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
        final visible = soda60FilterSortSongs(all, query: _query, sort: _sort);
        final filtering = _query.trim().isNotEmpty;
        // Artist pages lead with the hot tracks; the rest unfold
        // on request instead of burying the shelves below.
        final hotLimit = widget.kind == SodaDetailKind.artist &&
                !filtering &&
                _sort == SodaSongSort.original &&
                !_showAllHot
            ? 10
            : visible.length;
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
                child: SafeArea(
                  bottom: false,
                  child: AdaptiveContent(
                    maxWidth: 920,
                    child: CustomScrollView(
                      slivers: [
                        SliverAppBar(
                          backgroundColor: Colors.transparent,
                          pinned: true,
                          title: Text(
                            _title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          actions: [
                            if (widget.localPlaylist != null)
                              IconButton(
                                tooltip: '删除歌单',
                                icon:
                                    const Icon(CupertinoIcons.trash, size: 20),
                                onPressed: _confirmDeleteLocalPlaylist,
                              ),
                          ],
                        ),
                        SliverToBoxAdapter(child: _hero(context, all, visible)),
                        if (all.isNotEmpty) ...[
                          SliverToBoxAdapter(child: _searchBar(context)),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                  SodaLayout.inset,
                                  SodaLayout.md,
                                  SodaLayout.inset,
                                  SodaLayout.sm),
                              child: SectionHeader(
                                title: switch (widget.kind) {
                                  SodaDetailKind.artist => '热门歌曲',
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
                          ),
                          if (shown.isEmpty)
                            const SliverToBoxAdapter(
                              child: SodaEmptyState(
                                title: '没有匹配的歌曲',
                                icon: CupertinoIcons.search,
                                message: '换个关键词，或清空搜索看全部。',
                              ),
                            )
                          else if (widget.localPlaylist != null &&
                              !filtering &&
                              _sort == SodaSongSort.original)
                            // Local playlist, plain order: drag to
                            // reorder, remove per row. Filtering or
                            // sorting falls back to the plain list
                            // (remove still works there).
                            SliverReorderableList(
                              itemCount: shown.length,
                              // ignore: deprecated_member_use
                              onReorder: (from, to) => _reorderLocalPlaylist(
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
                                          _removeFromLocalPlaylist(shown[i]),
                                    ),
                                    ReorderableDragStartListener(
                                      index: i,
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 10),
                                        child: Icon(
                                            CupertinoIcons.line_horizontal_3,
                                            size: 18),
                                      ),
                                    ),
                                  ],
                                ),
                                onTap: () => player.playQueue(visible, i),
                              ),
                            )
                          else
                            SliverList.builder(
                              itemCount: shown.length,
                              itemBuilder: (context, i) => SongRow(
                                song: shown[i],
                                index: i,
                                playing: player.current?.id == shown[i].id,
                                equalizerPlaying: player.playing,
                                liked: store.isLiked(shown[i]),
                                onLike: () => store.toggleLiked(shown[i]),
                                trailing: widget.localPlaylist == null
                                    ? null
                                    : IconButton(
                                        tooltip: '移出歌单',
                                        icon: const Icon(
                                            CupertinoIcons.minus_circle,
                                            size: 20),
                                        onPressed: () =>
                                            _removeFromLocalPlaylist(shown[i]),
                                      ),
                                onTap: () => player.playQueue(visible, i),
                              ),
                            ),
                          if (shown.length < visible.length)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: SodaLayout.inset,
                                    vertical: SodaLayout.sm),
                                child: OutlinedButton(
                                  onPressed: () =>
                                      setState(() => _showAllHot = true),
                                  child: Text('展开全部 ${visible.length} 首'),
                                ),
                              ),
                            ),
                        ] else if (_loading)
                          const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.all(SodaLayout.xxxl),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircularProgressIndicator(),
                                    SizedBox(height: SodaLayout.md),
                                    Text('正在整理歌曲…'),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else
                          SliverToBoxAdapter(
                            child: Column(
                              children: [
                                SodaEmptyState(
                                  title:
                                      store.offline && widget.loadSongs != null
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
                          ),
                        ..._shelves(context, all),
                        const SliverToBoxAdapter(
                            child: SizedBox(height: SodaLayout.xxxl)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _hero(BuildContext context, List<Song> all, List<Song> visible) {
    final scheme = Theme.of(context).colorScheme;
    final cover = widget.cover ??
        all
            .map((s) => s.cover)
            .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null);
    final circular = widget.kind == SodaDetailKind.artist;
    Widget metaCapsule(String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: scheme.surface.withValues(alpha: 0.55),
            border: Border.all(
              color: scheme.onSurface.withValues(alpha: 0.10),
              width: 0.5,
            ),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: scheme.onSurfaceVariant,
            ),
          ),
        );

    Widget actions({required bool centered}) => Column(
          crossAxisAlignment:
              centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            PlayShuffleActions(
                songs: visible, player: player, playLabel: '播放全部'),
            const SizedBox(height: SodaLayout.md),
            Wrap(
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
                  title:
                      _batchRunning ? '下载中 $_batchDone/$_batchTotal' : '批量下载',
                  icon: CupertinoIcons.arrow_down_circle,
                  selected: _batchRunning,
                  onTap: all.isEmpty || _batchRunning
                      ? null
                      : () => _downloadAll(all),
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
            ),
          ],
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, SodaLayout.sm, SodaLayout.inset, SodaLayout.lg),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          children: [
            Positioned.fill(child: SodaDynamicBackdrop(cover: cover)),
            Padding(
              padding: const EdgeInsets.all(SodaLayout.xxl),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 640;
                  final side =
                      wide ? 208.0 : SodaLayout.heroSide(constraints.maxWidth);
                  final artwork = Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                          circular ? 999 : SodaLayout.heroCoverRadius),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.24),
                          blurRadius: 24,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: Cover(
                      url: cover,
                      size: side,
                      radius: circular ? 999 : SodaLayout.heroCoverRadius,
                    ),
                  );
                  final text = Column(
                    crossAxisAlignment: wide
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      if (widget.subtitle.isNotEmpty) ...[
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: wide ? TextAlign.start : TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: context.sodaAccent,
                          ),
                        ),
                        const SizedBox(height: SodaLayout.xs),
                      ],
                      Text(
                        _title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: wide ? TextAlign.start : TextAlign.center,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.6,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: SodaLayout.md),
                      metaCapsule(_loading && all.isEmpty
                          ? '正在整理…'
                          : soda60SongsMeta(all)),
                      const SizedBox(height: SodaLayout.lg),
                      actions(centered: !wide),
                    ],
                  );
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        artwork,
                        const SizedBox(width: SodaLayout.xxl),
                        Expanded(child: text),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      artwork,
                      const SizedBox(height: SodaLayout.xl),
                      text,
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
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

  CoverFlowLibraryItem _albumItem(AlbumItem album) => CoverFlowLibraryItem(
        title: album.name,
        subtitle: [
          if (album.artist.isNotEmpty) album.artist,
          if (album.year != null) '${album.year}',
        ].join(' · '),
        cover: album.cover,
        badge: album.isEpOrSingle ? 'EP·单曲' : '专辑',
        album: album,
      );

  List<Widget> _shelves(BuildContext context, List<Song> all) {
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
            title: 'EP·单曲',
            subtitle: '横着滑，点一张打开',
            itemCount: items.length,
            itemBuilder: (context, i) => _albumCard(context, items[i]),
          ));
        }
      } else {
        final albumItems = soda60AlbumGroups(all);
        if (albumItems.isNotEmpty) {
          shelves.add(_shelf(
            context,
            title: '专辑',
            subtitle: '按热门歌曲里的专辑整理，横着滑点一张打开',
            itemCount: albumItems.length,
            itemBuilder: (context, i) => _albumCard(context, albumItems[i]),
          ));
        }
      }
      if (_related.artists.isNotEmpty) {
        shelves.add(_shelf(
          context,
          title: '相似歌手',
          subtitle: '同名与相近歌手',
          itemCount: _related.artists.length,
          height: 148,
          itemBuilder: (context, i) =>
              _artistCard(context, _related.artists[i]),
        ));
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
            CoverFlowLibraryItem(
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
    return shelves;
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
              height: height,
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

  Widget _albumCard(BuildContext context, CoverFlowLibraryItem item) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: SodaLayout.md),
      child: SodaPressable(
        radius: SodaLayout.cardRadius,
        semanticLabel: '${item.title}，${item.subtitle}',
        onTap: () => soda60OpenLibraryItem(context,
            store: store, player: player, item: item),
        child: SizedBox(
          width: 136,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Cover(url: item.cover, size: 136, radius: 16),
              const SizedBox(height: SodaLayout.sm),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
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

  Widget _artistCard(BuildContext context, ArtistItem artist) {
    return Padding(
      padding: const EdgeInsets.only(right: SodaLayout.md),
      child: SodaPressable(
        radius: SodaLayout.cardRadius,
        semanticLabel: artist.name,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => SodaDetailPage.artist(
                store: store, player: player, artist: artist))),
        child: SizedBox(
          width: 104,
          child: Column(
            children: [
              Cover(url: artist.cover, size: 92, radius: 999),
              const SizedBox(height: SodaLayout.sm),
              Text(
                artist.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const Text('歌手', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}
