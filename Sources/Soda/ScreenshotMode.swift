import SwiftUI

#if DEBUG
/// Real cover art and synced lyrics fetched over the network for
/// CI screenshots, so pages show the actual song instead of
/// fixture art and placeholder lines. Debug only.
enum ScreenshotRealData {
    struct Payload {
        var cover: String?
        var lyrics: SodaLyrics?
    }
    private struct ITunes: Decodable {
        struct Result: Decodable {
            var trackName: String?
            var artworkUrl100: String?
        }
        var results: [Result]
    }
    private struct LRCLib: Decodable {
        var syncedLyrics: String?
    }
    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        return request
    }
    static func load() async -> Payload {
        async let cover = fetchCover()
        async let lyrics = fetchLyrics()
        return await Payload(cover: cover, lyrics: lyrics)
    }
    private static func fetchCover() async -> String? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: "Cruel Summer Taylor Swift"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(for: request(url)),
              let decoded = try? JSONDecoder().decode(ITunes.self, from: data)
        else { return nil }
        let hit = decoded.results.first { $0.trackName == "Cruel Summer" }
            ?? decoded.results.first
        return hit?.artworkUrl100?
            .replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
    }
    private static func fetchLyrics() async -> SodaLyrics? {
        var comps = URLComponents(string: "https://lrclib.net/api/get")
        comps?.queryItems = [
            URLQueryItem(name: "artist_name", value: "Taylor Swift"),
            URLQueryItem(name: "track_name", value: "Cruel Summer"),
            URLQueryItem(name: "album_name", value: "Lover"),
            URLQueryItem(name: "duration", value: "178"),
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(for: request(url)),
              let decoded = try? JSONDecoder().decode(LRCLib.self, from: data),
              let synced = decoded.syncedLyrics, !synced.isEmpty
        else { return nil }
        let parsed = SodaLyricsParser.parse(lrc: synced, yrc: "", translation: "")
        return parsed.isEmpty ? nil : parsed
    }
}

/// Deterministic same-song fixture used only by CI screenshots.
/// Release builds never include this entry point.
struct ScreenshotModeView: View {
    @EnvironmentObject var player: Player
    @State private var cover: String?
    let style: LyricsPresentationStyle

    var body: some View {
        ZStack {
            background
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                header
                LyricsView(presentation: style, tint: tint)
                    .padding(.horizontal, SodaLayout.inset)
            }
            .padding(.top, SodaSpacing.xl)
        }
        .onAppear { installFixture() }
        .task {
            let payload = await ScreenshotRealData.load()
            if let realCover = payload.cover {
                cover = realCover
                player.current?.cover = realCover
            }
            if let realLyrics = payload.lyrics {
                player.lyrics = realLyrics
                player.position = 55
                player.activeLyricIndex = realLyrics.activeIndex(at: 55)
            }
        }
    }

    /// Turntable/vinyl sit on a fixed cream ground, so every
    /// header line takes an explicit dark ink (title 11.6:1,
    /// subtitle/eyebrow above 5:1 on both creams) instead of
    /// semantic colours that turn white in dark mode. The
    /// poster header is page chrome, not lyrics: pin it to the
    /// default Dynamic Type size so the largest accessibility
    /// lyric size grows the lyric column only, never the
    /// song/artist header above it.
    @ViewBuilder private var header: some View {
        let onCream = style == .turntable || style == .vinyl
        let base = SodaPageHeader(
            eyebrow: "Soda UI 3.0", title: "Cruel Summer",
            subtitle: "\(styleName)歌词 · Taylor Swift",
            titleInk: onCream ? tint : nil,
            subtitleInk: onCream ? tint.opacity(0.72) : nil,
            eyebrowInk: onCream
                ? Color(red: 0.55, green: 0.32, blue: 0.12) : nil)
        if style == .poster {
            base.dynamicTypeSize(.large)
        } else {
            base
        }
    }

    private var styleName: String {
        switch style {
        case .classic: return "经典"
        case .karaoke: return "全屏逐字"
        case .poster: return "海报字幕"
        case .turntable: return "唱机时间线"
        case .glass: return "毛玻璃"
        case .vinyl: return "唱片内页"
        }
    }

    private var tint: Color {
        switch style {
        case .turntable, .vinyl: return Color(red: 0.22, green: 0.16, blue: 0.10)
        default: return .white
        }
    }

    @ViewBuilder private var background: some View {
        if let cover, style != .turntable, style != .vinyl {
            GeometryReader { geo in
                ZStack {
                    CoverImage(cover: cover, large: true)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: 36)
                    Color.black.opacity(0.45)
                }
            }
            .ignoresSafeArea()
        } else {
            gradientBackground
        }
    }

    @ViewBuilder private var gradientBackground: some View {
        switch style {
        case .classic:
            LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.22), .black],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        case .karaoke:
            LinearGradient(colors: [sodaDeep, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        case .poster:
            LinearGradient(colors: [Color(red: 0.08, green: 0.10, blue: 0.18), .black],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        case .turntable:
            Color(red: 0.96, green: 0.91, blue: 0.82).ignoresSafeArea()
        case .glass:
            LinearGradient(colors: [Color(red: 0.20, green: 0.42, blue: 0.62), Color(red: 0.08, green: 0.12, blue: 0.28)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
        case .vinyl:
            Color(red: 0.95, green: 0.92, blue: 0.85).ignoresSafeArea()
        }
    }

    private func installFixture() {
        let texts = [
            "清晨的光落在窗边",
            "风把旧故事吹远",
            "我们沿着海岸慢慢走",
            "把心事唱成一句晚安",
            "星星落在安静的海面",
            "明天还会再相见",
            "让旋律陪我们走远",
        ]
        player.current = Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover",
                              durationMS: 178_000, platform: .local, handle: "screenshot")
        player.position = 42.4
        player.duration = 178
        player.lyrics = SodaLyrics(lines: texts.enumerated().map { index, text in
            let start = Double(index) * 14 + 14
            let words = text.enumerated().map { offset, character in
                SodaLyricWord(text: String(character),
                              start: start + Double(offset) * 0.55,
                              duration: 0.55)
            }
            return SodaLyricLine(id: index, time: start, end: start + 6, text: text,
                                 translation: index == 2 ? "Walking slowly along the shore" : nil,
                                 words: words, hasWordTiming: true)
        })
        player.activeLyricIndex = 2
    }
}

enum ScreenshotMode {
    static var lyricsStyle: LyricsPresentationStyle? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-sodaScreenshotLyrics"),
              args.indices.contains(index + 1) else { return nil }
        return LyricsPresentationStyle(rawValue: args[index + 1])
    }
    static var page: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-sodaScreenshotPage"),
              args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
}

/// Every main interface, rendered with the same neutral fixture
/// songs so CI can capture the whole app without any account or
/// network data. Debug only.
struct ScreenshotPageView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @State private var cover: String?
    @State private var ready = false
    let page: String
    private var songs: [Song] {
        Self.songs.map { song in
            var song = song
            song.cover = cover
            return song
        }
    }
    static let songs: [Song] = [
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot1"),
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot2"),
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot3"),
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot4"),
    ]
    // No invented comments: the comments page shows its empty state.
    static let comments: [SongComment] = []
    var body: some View {
        Group {
            if ready {
                content
            } else {
                ProgressView()
            }
        }
        .onAppear { installFixture() }
        .task {
            let payload = await ScreenshotRealData.load()
            if let realCover = payload.cover {
                cover = realCover
                func stamp(_ list: [Song]) -> [Song] {
                    list.map { song in
                        var song = song
                        song.cover = realCover
                        return song
                    }
                }
                library.liked = stamp(library.liked)
                library.recent = stamp(library.recent)
                library.downloads = stamp(library.downloads)
                library.playlists = library.playlists.map { playlist in
                    var playlist = playlist
                    playlist.songs = stamp(playlist.songs)
                    return playlist
                }
                library.stats = library.stats.map { stat in
                    var stat = stat
                    stat.song.cover = realCover
                    return stat
                }
                player.current?.cover = realCover
                player.queue = stamp(player.queue)
            }
            if let realLyrics = payload.lyrics {
                player.lyrics = realLyrics
                player.position = 55
                player.activeLyricIndex = realLyrics.activeIndex(at: 55)
            }
            ready = true
        }
    }
    @ViewBuilder private var content: some View {
        Group {
            switch page {
            case "onboarding": OnboardingView()
            case "search": SearchView(fixtureKeyword: "Cruel Summer", fixtureResults: songs,
                                      fixtureArtists: [ArtistHit(id: "shot", name: "Taylor Swift", cover: cover, detail: "歌手")],
                                      fixtureAlbums: [AlbumHit(id: "shot", name: "Lover", artist: "Taylor Swift", cover: cover, detail: "专辑")],
                                      fixturePlaylists: [PlaylistHit(id: "shot", name: "Cruel Summer", cover: cover, detail: "歌单")])
            case "roam": NavigationStack { RoamView() }
            case "library": NavigationStack { LibraryView() }
            case "settings": NavigationStack { SettingsView() }
            case "themes": SettingsView(fixtureAppearanceOnly: true)
            case "liked": NavigationStack { SongListView(title: "我喜欢的音乐", songs: songs, live: .liked) }
            case "recent": NavigationStack { SongListView(title: "最近播放", songs: songs, live: .recent) }
            case "downloads": NavigationStack { DownloadsView() }
            case "import": ImportView()
            case "artist": NavigationStack { ArtistView(artist: ArtistHit(id: "shot", name: "Taylor Swift", cover: cover, detail: "歌手"), fixtureSongs: songs) }
            case "album": NavigationStack { AlbumView(album: AlbumHit(id: "shot", name: "Lover", artist: "Taylor Swift", cover: cover, detail: "专辑"), fixtureSongs: songs) }
            case "playlist": NavigationStack { PlaylistHitView(hit: PlaylistHit(id: "shot", name: "Cruel Summer", cover: cover, detail: "歌单"), fixtureSongs: songs) }
            case "hotsearch": SearchView(fixtureKeyword: "", fixtureHotWords: [])
            case "comments": CommentsView(song: songs[0], fixtureComments: Self.comments)
            case "report": NavigationStack { ReportView() }
            case "diagnostics": NavigationStack { DiagnosticsView() }
            case "storage": NavigationStack { StorageSpaceView() }
            case "car": CarModeView()
            case "offline": OfflineView()
            case "ringtone": RingtoneView()
            case "poster": LyricPosterView()
            case "player": PlayerView()
            case "coverflow": CoverFlowView()
            default: ContentView()
            }
        }
    }
    private func installFixture() {
        if library.liked.isEmpty { library.liked = songs }
        if library.recent.isEmpty { library.recent = songs }
        if library.downloads.isEmpty {
            // Real local files so downloads/offline pages list them.
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Downloads")
            try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            library.downloads = songs.prefix(2).enumerated().map { index, song in
                var song = song
                let name = "cruel-summer-\(index + 1).m4a"
                try? Data().write(to: docs.appendingPathComponent(name))
                song.localFile = name
                return song
            }
        }
        if library.playlists.isEmpty {
            library.playlists = [Playlist(id: "shot-list", name: "Cruel Summer", songs: songs)]
        }
        // No invented play counts or failure records in screenshots:
        // report and diagnostics pages show their clean empty states.
        library.stats = []
        library.todayPlays = 0
        library.playDays = [:]
        SodaDiagnostics.shared.clear()
        if player.current == nil {
            player.current = songs[0]
            player.position = 42.4
            player.duration = 178
            player.queue = songs
        }
    }
}
#endif
