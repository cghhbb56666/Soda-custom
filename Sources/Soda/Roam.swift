import SwiftUI

// Roam: recommendations grown from what is actually played on this
// device. Seeds are the most-played / most-recent / liked songs held
// in Library; candidates come from similar-song lookup for those
// seeds and from other songs by the artists played most. Songs
// already played, liked, downloaded or in recent plays are excluded,
// so the page surfaces other songs, not the same list again. No
// account, no server profile: the taste data never leaves the phone,
// only the same public search / similar-song requests search uses.

struct RoamItem: Identifiable, Equatable {
    var song: Song
    var reason: String
    var id: String { song.id }
}

enum RoamService {
    private struct Seed {
        var song: Song
        var weight: Double
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static func primaryArtist(_ artist: String) -> String {
        let first = artist.components(separatedBy: "/").first ?? artist
        return first.trimmingCharacters(in: .whitespaces)
    }

    private static func key(_ song: Song) -> String {
        normalize(song.name) + "|" + normalize(primaryArtist(song.artist))
    }

    /// Weighted seeds from play counts, recency and likes. `batch`
    /// rotates through the seed pool so 换一批 really changes the mix
    /// instead of reshuffling the same top songs.
    private static func seeds(stats: [PlayStat], liked: [Song],
                              recent: [Song], batch: Int) -> [Seed] {
        var byKey: [String: Seed] = [:]
        let now = Date().timeIntervalSince1970 * 1000
        for stat in stats where stat.song.platform != .local {
            let ageDays = max((now - Double(stat.lastMS)) / 86_400_000, 0)
            let recency = ageDays < 1 ? 3.0 : ageDays < 7 ? 2.0 : ageDays < 30 ? 1.0 : 0.0
            let weight = Double(stat.count) * 2 + recency
            let k = key(stat.song)
            if let old = byKey[k] {
                byKey[k] = Seed(song: old.song, weight: old.weight + weight)
            } else {
                byKey[k] = Seed(song: stat.song, weight: weight)
            }
        }
        for song in liked where song.platform != .local {
            let k = key(song)
            if let old = byKey[k] {
                byKey[k] = Seed(song: old.song, weight: old.weight + 3)
            } else {
                byKey[k] = Seed(song: song, weight: 3)
            }
        }
        for (index, song) in recent.prefix(10).enumerated() where song.platform != .local {
            let k = key(song)
            let bonus = Double(10 - index) * 0.3
            if let old = byKey[k] {
                byKey[k] = Seed(song: old.song, weight: old.weight + bonus)
            } else {
                byKey[k] = Seed(song: song, weight: bonus)
            }
        }
        let pool = byKey.values.sorted { $0.weight > $1.weight }
        guard pool.count > 12 else { return pool }
        let start = (batch * 6) % pool.count
        return (0..<12).map { pool[(start + $0) % pool.count] }
    }

    static func recommend(stats: [PlayStat], liked: [Song], recent: [Song],
                          downloads: [Song], batch: Int) async -> (items: [RoamItem], artists: [String]) {
        let seedList = seeds(stats: stats, liked: liked, recent: recent, batch: batch)
        guard !seedList.isEmpty else { return ([], []) }

        var known = Set<String>()
        // Only seeds, liked, recent and downloads are excluded:
        // excluding every song ever played starved the page down
        // to a handful of songs.
        for song in seedList.map(\.song) + liked + Array(recent.prefix(10)) + downloads {
            known.insert(key(song))
            known.insert(song.id)
        }

        // Artists played most, for the header and artist candidates.
        var artistWeight: [String: Double] = [:]
        for seed in seedList {
            let artist = primaryArtist(seed.song.artist)
            if !artist.isEmpty { artistWeight[artist, default: 0] += seed.weight }
        }
        let topArtists = artistWeight.sorted { $0.value > $1.value }.map(\.key)
        let artistSeeds = Array(topArtists.prefix(8))

        // Candidate lanes run together: similar songs per seed, and
        // other songs by the most-played artists (page rotates with
        // the batch so 换一批 digs deeper instead of repeating).
        var lanes: [[(Song, String, Double)]] = []
        await withTaskGroup(of: [(Song, String, Double)].self) { group in
            for seed in seedList where seed.song.platform == .netease {
                group.addTask {
                    guard !Task.isCancelled else { return [] }
                    let songs = await similarSongs(seed.song.handle, offset: (batch % 3) * 20)
                    guard !Task.isCancelled else { return [] }
                    return songs.enumerated().map { index, song in
                        (song, "因为你常听《\(seed.song.name)》",
                         seed.weight / Double(index + 2))
                    }
                }
            }
            // One page per artist: three pages each across eight
            // artists, every search fanning out to several lines,
            // was a request storm that also kept running after
            // leaving the page.
            for artist in artistSeeds {
                let weight = artistWeight[artist] ?? 1
                for pageIndex in 0..<1 {
                group.addTask {
                    guard !Task.isCancelled else { return [] }
                    let page = await SearchService.searchPage(artist, page: (batch + pageIndex) % 4)
                    guard !Task.isCancelled else { return [] }
                    return page.songs.enumerated().compactMap { index, song in
                        guard normalize(song.artist).contains(normalize(artist)) else { return nil }
                        return (song, "你常听 \(artist)", weight / Double(index + 3 + pageIndex * 10))
                    }
                }
                }
            }
            for await lane in group {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                lanes.append(lane)
            }
        }

        // Aggregate by song across lanes: a song several seeds point
        // to ranks higher. Prefer the QQ copy when platforms repeat
        // the same song, matching search order.
        var scored: [String: (song: Song, reason: String, score: Double)] = [:]
        func platformRank(_ song: Song) -> Int {
            switch song.platform {
            case .qq: return 0
            case .netease: return 1
            case .kugou: return 2
            default: return 3
            }
        }
        for lane in lanes {
            for (song, reason, score) in lane {
                let k = key(song)
                guard !known.contains(k), !known.contains(song.id),
                      !song.name.isEmpty, !song.handle.isEmpty,
                      song.platform != .local else { continue }
                if var old = scored[k] {
                    old.score += score
                    if platformRank(song) < platformRank(old.song) {
                        old.song = song
                        old.reason = reason
                    }
                    scored[k] = old
                } else {
                    scored[k] = (song, reason, score)
                }
            }
        }

        // Rank, then cap per artist so one favourite cannot flood
        // the whole page.
        let ranked = scored.values.sorted { $0.score > $1.score }
        var perArtist: [String: Int] = [:]
        var items: [RoamItem] = []
        for entry in ranked {
            let artist = normalize(primaryArtist(entry.song.artist))
            let count = perArtist[artist, default: 0]
            if count >= 10 { continue }
            perArtist[artist] = count + 1
            items.append(RoamItem(song: entry.song, reason: entry.reason))
            if items.count >= 100 { break }
        }
        return (items, Array(topArtists.prefix(3)))
    }

    private static func similarSongs(_ id: String, offset: Int) async -> [Song] {
        let url = Net.url(NativeSourceConfig.current.endpoint("wySimilar", "https://music.163.com/api/discovery/simiSong"),
                          [("songid", id), ("offset", "\(offset)"), ("limit", "50")])
        guard let json = try? await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"),
                                             timeout: 5) else { return [] }
        return Net.list(json["songs"]).map(SearchService.neteaseSong)
            .filter { !$0.handle.isEmpty && !$0.name.isEmpty }
    }
}

struct RoamView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    var onSearch: () -> Void = {}
    var onLibrary: () -> Void = {}
    @State private var items: [RoamItem] = []
    @State private var artists: [String] = []
    @State private var loading = false
    @State private var loaded = false
    @State private var failed = false
    @State private var batch = 0
    @State private var loadTask: Task<Void, Never>?
    @State private var loadGeneration = 0

    private var hasHistory: Bool {
        !library.stats.isEmpty || !library.liked.isEmpty || !library.recent.isEmpty
    }
    private var songs: [Song] { items.map(\.song) }
    private var continueSong: Song? { player.current ?? library.recent.first }
    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: return "早上好"
        case 11..<14: return "中午好"
        case 14..<18: return "下午好"
        default: return "晚上好"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                    header
                    searchEntry
                    if let continueSong { continueCard(continueSong) }
                    if !library.recent.isEmpty { recentSection }
                    recommendationSection
                    Color.clear.frame(height: 96)
                }
                .padding(.horizontal, SodaLayout.inset)
                .padding(.top, SodaSpacing.sm)
            }
            .themeBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { batch += 1; load() } label: {
                        Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(loading || !hasHistory)
                }
            }
            .refreshable {
                batch += 1
                loadGeneration += 1
                let generation = loadGeneration
                loadTask?.cancel()
                loading = false
                await loadAndWait(generation: generation)
            }
        }
        .onAppear {
            if !loaded || (items.isEmpty && hasHistory && !loading) { load() }
        }
        .onDisappear {
            loadGeneration += 1
            loadTask?.cancel()
            loadTask = nil
            loading = false
        }
    }

    private var header: some View {
        SodaPageHeader(eyebrow: "Soda · Roam", title: greeting,
                       subtitle: hasHistory ? "从你常听的歌出发，继续往下听。" : "先播几首，Soda 会逐渐整理你的漫游。")
    }

    private var searchEntry: some View {
        Button(action: onSearch) {
            HStack(spacing: SodaSpacing.md) {
                Image(systemName: "magnifyingglass").font(.headline.weight(.semibold)).foregroundStyle(sodaColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("想听什么？").font(.headline).foregroundStyle(.primary)
                    Text("歌曲、歌手、专辑、歌单").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(SodaSpacing.lg)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
        .buttonStyle(SodaPressButtonStyle())
        .accessibilityHint("打开搜索")
    }

    private func continueCard(_ song: Song) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: player.current == nil ? "继续播放" : "正在播放", subtitle: "接着刚才的音乐")
            HStack(spacing: SodaSpacing.lg) {
                CoverView(song: song, size: 76)
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.name).font(.title3.weight(.bold)).tracking(-0.3).lineLimit(2)
                    Text(song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    if !song.album.isEmpty {
                        Text(song.album).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                SodaIconButton(
                    icon: player.current?.id == song.id && player.isPlaying ? "pause.fill" : "play.fill",
                    label: player.current?.id == song.id && player.isPlaying ? "暂停" : "继续播放 \(song.name)",
                    filled: true, diameter: 52) {
                    if player.current?.id == song.id { player.toggle() }
                    else { player.play(song, in: library.recent.isEmpty ? [song] : library.recent) }
                }
            }
            .padding(SodaSpacing.lg)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "最近播放", subtitle: "点封面直接播放",
                              actionTitle: "资料库", action: onLibrary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: SodaSpacing.md) {
                    ForEach(Array(library.recent.prefix(12))) { song in
                        Button { player.play(song, in: library.recent) } label: {
                            VStack(alignment: .leading, spacing: SodaSpacing.sm) {
                                SodaArtwork(cover: song.cover, size: 118,
                                            isPlaying: player.current?.id == song.id && player.isPlaying)
                                Text(song.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 118, alignment: .leading)
                        }
                        .buttonStyle(SodaPressButtonStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder private var recommendationSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "为你漫游",
                              subtitle: artists.isEmpty ? "按你平时播放的歌推荐" : "根据你常听的 \(artists.joined(separator: "、")) 推荐")
            if loading && items.isEmpty {
                SodaLoadingState(text: "按你常听的歌找歌")
            } else if !hasHistory {
                SodaEmptyState(title: "先播放几首歌", icon: "dot.radiowaves.left.and.right",
                               message: "有播放记录后，这里会出现更合口味的推荐。")
                SodaButton(title: "去搜索", icon: "magnifyingglass",
                           kind: .primary, expands: false, action: onSearch)
            } else if items.isEmpty {
                SodaEmptyState(title: failed ? "没找着推荐" : "暂时没有新推荐",
                               icon: "dot.radiowaves.left.and.right", message: "换一批再试一次。")
                SodaButton(title: "换一批", icon: "arrow.triangle.2.circlepath",
                           kind: .primary, expands: false) {
                    batch += 1
                    load()
                }
            } else {
                PlayShuffleActions(songs: songs,
                                   recommendationSource: "roam")
                VStack(spacing: SodaSpacing.sm) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 0) {
                            SongRow(song: item.song, list: songs,
                                    recommendationSource: "roam")
                            Text(item.reason).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                .padding(.leading, SodaLayout.trackArtwork + 22).padding(.bottom, 4)
                        }
                        .padding(.horizontal, SodaSpacing.xs)
                        .background(Color.primary.opacity(0.025),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.05),
                                          lineWidth: SodaElevation.hairline))
                    }
                }
            }
        }
    }

    private func load() {
        guard !loading else { return }
        loadGeneration += 1
        let generation = loadGeneration
        loadTask?.cancel()
        loadTask = Task { await loadAndWait(generation: generation) }
    }

    private func loadAndWait(generation: Int? = nil) async {
        guard hasHistory, !loading else { return }
        loading = true
        defer {
            if generation == nil || generation == loadGeneration {
                loading = false
                loadTask = nil
            }
        }
        let result = await RoamService.recommend(
            stats: library.stats, liked: library.liked,
            recent: library.recent, downloads: library.downloads, batch: batch)
        guard !Task.isCancelled,
              generation == nil || generation == loadGeneration else { return }
        if !result.items.isEmpty {
            let queued = Set(player.queue.map(\.id))
            items = await MainActor.run {
                SodaRecommender.ranked(result.items, library: library,
                                       queueIDs: queued,
                                       limit: 50, artistCap: 2)
            }
            artists = result.artists
            failed = false
        } else if items.isEmpty {
            failed = true
        }
        loaded = true
    }
}
