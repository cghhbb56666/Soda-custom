import SwiftUI

// Soda 3.0 discovery surfaces: Smart Discovery, Soda Radio
// and Mood. Candidates come from the same Roam engine and public
// search the rest of the app uses, seeded by what is actually
// played and liked on this device. Feedback is stored locally
// and filters later lists.

/// Feedback menu attached to recommendation rows.
struct Soda30FeedbackMenu: View {
    let song: Song
    var onFeedback: () -> Void = {}
    @ObservedObject private var store = SodaFeedbackStore.shared

    var body: some View {
        Menu {
            Button {
                store.dislike(song)
                onFeedback()
            } label: { Label("不喜欢", systemImage: "hand.thumbsdown") }
            Button {
                store.reduceArtist(song)
                onFeedback()
            } label: { Label("减少这位歌手", systemImage: "person.crop.circle.badge.minus") }
            Button(role: .destructive) {
                store.neverRecommend(song)
                onFeedback()
            } label: { Label("不再推荐这首", systemImage: "eye.slash") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("对 \(song.name) 的反馈")
    }
}

/// A titled song section with play-all and optional reasons.
struct Soda30SongSection: View {
    let title: String
    var subtitle: String? = nil
    let items: [RoamItem]
    var showFeedback: Bool = false
    var onFeedback: () -> Void = {}

    private var songs: [Song] { return items.map(\.song) }

    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: title, subtitle: subtitle)
            if items.isEmpty {
                SodaEmptyState(title: "暂时没有歌", icon: "music.note",
                               message: "多播几首，或换一批再看看。")
            } else {
                PlayShuffleActions(songs: songs,
                                   recommendationSource: "recommendation")
                VStack(spacing: SodaSpacing.sm) {
                    ForEach(items) { item in
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                SongRow(song: item.song, list: songs,
                                    recommendationSource: "recommendation")
                                if !item.reason.isEmpty {
                                    Text(item.reason).font(.caption2)
                                        .foregroundStyle(.tertiary).lineLimit(1)
                                        .padding(.leading, SodaLayout.trackArtwork + 22)
                                        .padding(.bottom, 4)
                                }
                            }
                            if showFeedback {
                                Soda30FeedbackMenu(song: item.song, onFeedback: onFeedback)
                            }
                        }
                        .padding(.horizontal, SodaSpacing.xs)
                        .background(Color.primary.opacity(0.025),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                    }
                }
            }
        }
    }
}

// MARK: - Smart Discovery

struct SodaDiscoveryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @State private var roamItems: [RoamItem] = []
    @State private var dailyItems: [RoamItem] = []
    @State private var similarItems: [RoamItem] = []
    @State private var artistItems: [RoamItem] = []
    @State private var selectedArtist: String?
    @State private var newItems: [RoamItem] = []
    @State private var albumItems: [RoamItem] = []
    @State private var styleItems: [RoamItem] = []
    @State private var selectedStyle: String?
    @State private var loading = false
    @State private var failed = false
    @State private var fromCache = false
    @State private var batch = 0
    @State private var loadGeneration = 0
    @State private var discoveryTask: Task<Void, Never>?
    @State private var selectionTask: Task<Void, Never>?
    private let exploreStyles = ["流行", "摇滚", "民谣", "电子", "爵士", "轻音乐"]

    private var hasHistory: Bool {
        return !library.stats.isEmpty || !library.liked.isEmpty || !library.recent.isEmpty
    }

    private var gemItems: [RoamItem] {
        let tail = Array(roamItems.dropFirst(30).prefix(20))
        if !tail.isEmpty { return tail }
        return library.stats.filter { $0.count == 1 }.prefix(20).map {
            RoamItem(song: $0.song, reason: "只听过一次，再听听看")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "智能发现",
                               subtitle: "推荐原因都写在歌下面，不喜欢就点右边的菜单告诉 Soda。")
                if fromCache {
                    Text("先显示今天缓存的推荐，正在后台刷新。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if failed && roamItems.isEmpty && dailyItems.isEmpty
                    && newItems.isEmpty {
                    SodaErrorState(message: "推荐没加载出来，检查网络后重试。") {
                        batch += 1
                        load()
                    }
                } else if loading && roamItems.isEmpty && dailyItems.isEmpty {
                    SodaLoadingState(text: "按你常听的歌找歌")
                } else if !hasHistory {
                    SodaEmptyState(title: "先播放几首歌", icon: "sparkles",
                                   message: "有播放记录后，这里会出现更合口味的推荐。")
                    Soda30SongSection(title: "今日热门", subtitle: "先从大家都在听的开始",
                                      items: dailyItems, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                } else {
                    Soda30SongSection(title: "每日推荐",
                                      subtitle: "按今天的日期和你的收藏与常听排的",
                                      items: dailyItems, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                    if let current = player.current {
                        Soda30SongSection(title: "与正在播放相似",
                                          subtitle: "因为你在听《\(current.name)》",
                                          items: similarItems, showFeedback: true,
                                          onFeedback: { applyFeedback() })
                    }
                    artistSection
                    albumExploreSection
                    styleExploreSection
                    Soda30SongSection(title: "新歌",
                                      subtitle: "最近的新歌，先听听看",
                                      items: newItems, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                    Soda30SongSection(title: "冷门宝藏",
                                      subtitle: "不那么热门，但可能正合口味",
                                      items: gemItems, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                    Soda30SongSection(title: "为你漫游",
                                      subtitle: "根据常听的歌和歌手",
                                      items: Array(roamItems.prefix(30)),
                                      showFeedback: true,
                                      onFeedback: { applyFeedback() })
                }
                if feedbackStore.blockedCount > 0 {
                    SodaButton(title: "清除推荐反馈（\(feedbackStore.blockedCount) 条）",
                               icon: "arrow.uturn.backward", kind: .secondary) {
                        feedbackStore.reset()
                        batch += 1
                        load()
                    }
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("智能发现")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { batch += 1; load() } label: {
                    Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(loading)
            }
        }
        .refreshable {
            batch += 1
            loadGeneration += 1
            let generation = loadGeneration
            discoveryTask?.cancel()
            loading = false
            await loadAndWait(generation: generation)
        }
        .onAppear {
            if roamItems.isEmpty && dailyItems.isEmpty {
                if let cached = SodaDiscoveryCache.load(now: Date()) {
                    dailyItems = cached.daily.map {
                        RoamItem(song: $0,
                                 reason: cached.reasons[$0.id] ?? "每日推荐")
                    }
                    roamItems = cached.roam.map {
                        RoamItem(song: $0,
                                 reason: cached.reasons[$0.id] ?? "为你漫游")
                    }
                    fromCache = true
                }
                load()
            }
        }
        .onDisappear {
            loadGeneration += 1
            discoveryTask?.cancel()
            discoveryTask = nil
            selectionTask?.cancel()
            selectionTask = nil
            loading = false
        }
    }

    private var albumExploreSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "专辑探索",
                              subtitle: "你常听专辑之外的同歌手专辑歌")
            if albumItems.isEmpty {
                SodaEmptyState(title: "暂时没有专辑推荐", icon: "square.stack",
                               message: "多播几张专辑，这里会出现探索推荐。")
            } else {
                Soda30SongSection(title: "专辑里的歌",
                                  subtitle: "按你常听的专辑歌手找",
                                  items: albumItems, showFeedback: true,
                                  onFeedback: { applyFeedback() })
            }
        }
    }

    private var styleExploreSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "风格探索", subtitle: "换个风格听听")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SodaSpacing.sm) {
                    ForEach(exploreStyles, id: \.self) { style in
                        Button { loadStyle(style) } label: {
                            SodaChip(title: style,
                                     selected: selectedStyle == style)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            if selectedStyle != nil {
                Soda30SongSection(title: selectedStyle ?? "",
                                  subtitle: "这个风格的歌",
                                  items: styleItems, showFeedback: true,
                                  onFeedback: { applyFeedback() })
            }
        }
    }

    private var artistSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "歌手探索", subtitle: "你常听的歌手，还有没听过的歌")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SodaSpacing.sm) {
                    ForEach(library.topArtists.map { $0.0 }, id: \.self) { artist in
                        Button { loadArtist(artist) } label: {
                            SodaChip(title: artist, icon: "person.fill",
                                     selected: selectedArtist == artist)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            if selectedArtist != nil {
                Soda30SongSection(title: selectedArtist ?? "",
                                  subtitle: "这位歌手的更多歌曲",
                                  items: artistItems, showFeedback: true,
                                  onFeedback: { applyFeedback() })
            }
        }
    }

    private func applyFeedback() {
        let now = Date()
        let feedback = feedbackStore.feedback
        roamItems = feedback.filterItems(roamItems, now: now)
        dailyItems = feedback.filterItems(dailyItems, now: now)
        similarItems = feedback.filterItems(similarItems, now: now)
        artistItems = feedback.filterItems(artistItems, now: now)
        newItems = feedback.filterItems(newItems, now: now)
        albumItems = feedback.filterItems(albumItems, now: now)
        styleItems = feedback.filterItems(styleItems, now: now)
    }

    private func load() {
        guard !loading else { return }
        loadGeneration += 1
        let generation = loadGeneration
        discoveryTask?.cancel()
        discoveryTask = Task { @MainActor in
            await loadAndWait(generation: generation)
        }
    }

    @MainActor
    private func loadAndWait(generation: Int) async {
        guard !loading else { return }
        loading = true
        failed = false
        defer {
            if generation == loadGeneration {
                loading = false
                discoveryTask = nil
            }
        }
        if hasHistory {
            let result = await RoamService.recommend(
                stats: library.stats, liked: library.liked,
                recent: library.recent, downloads: library.downloads,
                batch: batch)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            if !result.items.isEmpty { roamItems = result.items }
        }
        await loadDaily()
        guard !Task.isCancelled, generation == loadGeneration else { return }
        await loadSimilar()
        guard !Task.isCancelled, generation == loadGeneration else { return }
        await loadNew()
        guard !Task.isCancelled, generation == loadGeneration else { return }
        await loadAlbumExplore()
        guard !Task.isCancelled, generation == loadGeneration else { return }
        applyFeedback()
        // Rank every discovery list with the 4.0 profile
            // scorer (event weights + feedback + queue exclusion
            // + same-recording dedupe). Daily stays date-seeded
            // from the user's own library by design.
        let queued = Set(player.queue.map(\.id))
        roamItems = SodaRecommender.ranked(
            roamItems, library: library, queueIDs: queued,
            limit: 50, artistCap: 2)
        similarItems = SodaRecommender.ranked(
            similarItems, library: library, queueIDs: queued,
            limit: 20, artistCap: 5)
        newItems = SodaRecommender.ranked(
            newItems, library: library, queueIDs: queued,
            limit: 20, artistCap: 2)
        albumItems = SodaRecommender.ranked(
            albumItems, library: library, queueIDs: queued,
            limit: 20, artistCap: 3)
        failed = roamItems.isEmpty && dailyItems.isEmpty
            && newItems.isEmpty && !fromCache
        if !dailyItems.isEmpty || !roamItems.isEmpty {
            SodaDiscoveryCache.save(daily: dailyItems, roam: roamItems,
                                    now: Date())
            fromCache = false
        }
    }

    private func loadNew() async {
        let page = await SearchService.searchPage("新歌", page: batch % 4)
        guard !Task.isCancelled else { return }
        let known = Set(library.stats.map(\.song.id))
        let songs = Soda30Logic.deduped(page.songs)
            .filter { !known.contains($0.id) }
        if !songs.isEmpty {
            newItems = songs.prefix(20).map {
                RoamItem(song: $0, reason: "新歌 · 还没听过")
            }
        }
    }

    private func loadAlbumExplore() async {
        let dna = SodaStats.dna(stats: library.stats,
                                playDays: library.playDays,
                                playHours: library.playHours)
        guard let album = dna.topAlbums.first?.0 else {
            albumItems = []
            return
        }
        let page = await SearchService.searchPage(album, page: 0)
        guard !Task.isCancelled else { return }
        let known = Set(library.stats.map(\.song.id))
        let songs = Soda30Logic.deduped(page.songs)
            .filter { !known.contains($0.id) }
        albumItems = songs.prefix(20).map {
            RoamItem(song: $0, reason: "你常听专辑《\(album)》")
        }
    }

    private func loadStyle(_ style: String) {
        selectedStyle = style
        selectionTask?.cancel()
        selectionTask = Task { @MainActor in
            let page = await SearchService.searchPage(style + " 新歌",
                                                      page: batch % 4)
            guard !Task.isCancelled, selectedStyle == style else { return }
            let songs = Soda30Logic.deduped(page.songs)
            styleItems = SodaRecommender.ranked(
                songs.map { RoamItem(song: $0, reason: "\(style)风格探索") },
                library: library, limit: 30, artistCap: 2)
            applyFeedback()
            selectionTask = nil
        }
    }

    private func loadDaily() async {
        if hasHistory {
            let pool = Soda30Logic.deduped(
                library.liked + library.recent
                + library.stats.sorted { $0.count > $1.count }.prefix(40).map(\.song)
                + roamItems.prefix(40).map(\.song))
            let shuffled = Soda30Logic.seededShuffle(pool, seed: Soda30Logic.dateSeed(Date()))
            dailyItems = shuffled.prefix(20).map {
                RoamItem(song: $0, reason: "每日推荐 · 来自你的收藏与常听")
            }
        } else {
            let page = await SearchService.searchPage("热门歌曲", page: 0)
            guard !Task.isCancelled else { return }
            dailyItems = Soda30Logic.deduped(page.songs).prefix(20).map {
                RoamItem(song: $0, reason: "今日热门搜索")
            }
        }
    }

    private func loadSimilar() async {
        guard let current = player.current else {
            similarItems = []
            return
        }
        let fromRoam = roamItems.filter { $0.reason.contains(current.name) }
        if fromRoam.count >= 5 {
            similarItems = Array(fromRoam.prefix(20))
            return
        }
        let artist = Soda30Logic.primaryArtist(current.artist)
        let page = await SearchService.searchPage(artist, page: 0)
        guard !Task.isCancelled else { return }
        let songs = Soda30Logic.deduped(page.songs)
            .filter { $0.id != current.id }
        similarItems = songs.prefix(20).map {
            RoamItem(song: $0, reason: "与 \(artist) 的歌相近")
        }
    }

    private func loadArtist(_ artist: String) {
        selectedArtist = artist
        selectionTask?.cancel()
        selectionTask = Task { @MainActor in
            let page = await SearchService.searchPage(artist, page: batch % 4)
            guard !Task.isCancelled, selectedArtist == artist else { return }
            let songs = Soda30Logic.deduped(page.songs).filter {
                Soda30Logic.normalize($0.artist)
                    .contains(Soda30Logic.normalize(artist))
            }
            artistItems = SodaRecommender.ranked(
                songs.map { RoamItem(song: $0, reason: "你常听 \(artist)") },
                library: library, limit: 30, artistCap: 30)
            applyFeedback()
            selectionTask = nil
        }
    }
}

// MARK: - Soda Radio

struct SodaRadioView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @ObservedObject private var historyStore = SodaRadioHistoryStore.shared
    @ObservedObject private var network = NetworkMonitor.shared
    @State private var showPlayer = false
    @State private var stationName: String?
    /// Which station is running, so 重新生成 and the refill
    /// fetch more of the same station instead of silently
    /// falling back to the personal mix for every station.
    private enum StationKind {
        case mine, similar, artist, album
        case style(String), mood(SodaMood)
        var artistCap: Int {
            switch self {
            case .artist, .album: return 30
            default: return 3
            }
        }
    }
    @State private var stationKind: StationKind = .mine
    @State private var savedQueue: [Song] = []
    @State private var savedCurrent: Song?
    @State private var loading = false
    @State private var batch = 0
    @State private var message: String?
    @State private var stationTask: Task<Void, Never>?
    @State private var stationGeneration = 0

    private let styles = ["流行", "摇滚", "民谣", "电子", "爵士", "古典", "说唱", "轻音乐"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "Soda 电台",
                               subtitle: "选一个电台，一直播下去；退出会恢复原来的队列。")
                if network.isOffline {
                    Label("现在离线，电台会先播队列里的歌，联网后自动补歌。",
                          systemImage: "wifi.slash")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let stationName {
                    activeSection(stationName)
                }
                stationSection
                styleSection
                moodSection
                historySection
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("Soda 电台")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: player.current?.id) { _ in refillIfNeeded() }
        .onChange(of: network.isOffline) { offline in
            // Network came back mid-station: top the queue up
            // again instead of waiting for the next song change.
            if !offline, stationName != nil {
                message = "网络恢复，正在给电台补歌。"
                refillIfNeeded(force: true)
            }
        }
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView()
                .sodaClearPresentationBackground()
                .environmentObject(player)
                .environmentObject(library)
                .modifier(PlayerPresentationBackground())
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "电台历史", subtitle: "最近开过的电台")
            if historyStore.entries.isEmpty {
                Text("还没有开过电台。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(historyStore.entries.prefix(8)) { entry in
                        HStack {
                            Text(entry.stationName).lineLimit(1)
                            Spacer()
                            Text(Date(timeIntervalSince1970:
                                        Double(entry.startedAtMS) / 1000)
                                .formatted(date: .abbreviated,
                                           time: .shortened))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                 style: .continuous))
                SodaButton(title: "清空电台历史", icon: "trash",
                           kind: .ghost) { historyStore.clear() }
            }
        }
    }

    private func activeSection(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: name, subtitle: "队列里还有 \(player.queue.count) 首")
            if let current = player.current {
                Button { showPlayer = true } label: {
                    HStack(spacing: SodaSpacing.lg) {
                        CoverView(song: current, size: 64)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(current.name).font(.headline).lineLimit(1)
                                .foregroundStyle(.primary)
                            Text(current.artist).font(.subheadline)
                                .foregroundStyle(.secondary).lineLimit(1)
                            Text("点开进播放页看详情和歌词")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(SodaSpacing.lg)
                    .background(Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HStack(spacing: SodaSpacing.sm) {
                    SodaButton(title: player.isPlaying ? "暂停" : "播放",
                               icon: player.isPlaying ? "pause.fill" : "play.fill",
                               kind: .primary) { player.toggle() }
                    SodaButton(title: "跳过", icon: "forward.fill", kind: .secondary) {
                        player.next()
                    }
                }
                HStack(spacing: SodaSpacing.sm) {
                    SodaButton(title: library.isLiked(current) ? "已喜欢" : "喜欢",
                               icon: library.isLiked(current) ? "heart.fill" : "heart",
                               kind: .secondary) { library.toggleLike(current) }
                    SodaButton(title: "不喜欢", icon: "hand.thumbsdown", kind: .secondary) {
                        feedbackStore.dislike(current)
                        player.next()
                    }
                }
                HStack(spacing: SodaSpacing.sm) {
                    SodaButton(title: "重新生成", icon: "arrow.triangle.2.circlepath",
                               kind: .secondary, isLoading: loading) {
                        regenerate()
                    }
                    SodaButton(title: "退出电台", icon: "xmark", kind: .ghost) {
                        exitStation()
                    }
                }
            }
            VStack(spacing: SodaSpacing.sm) {
                ForEach(player.queue) { song in
                    SongRow(song: song, list: player.queue)
                }
            }
        }
    }

    private var stationSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "电台", subtitle: "从你的记录和正在播放出发")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                      spacing: SodaSpacing.md) {
                stationCard("我的电台", "按常听的歌一直播", "person.wave.2.fill") {
                    start(name: "我的电台", kind: .mine) { await roamCandidates() }
                }
                stationCard("相似电台", "和正在播放的歌相近", "waveform") {
                    start(name: "相似电台", kind: .similar) { await similarCandidates() }
                }
                stationCard("歌手电台", "常听歌手的歌", "person.fill") {
                    start(name: "歌手电台", kind: .artist) { await artistCandidates() }
                }
                stationCard("专辑电台", "正在播放的专辑", "square.stack.fill") {
                    start(name: "专辑电台", kind: .album) { await albumCandidates() }
                }
            }
            if loading {
                SodaLoadingState(text: "正在准备电台")
            }
        }
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "风格电台", subtitle: "按风格找歌")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: SodaSpacing.sm)],
                      spacing: SodaSpacing.sm) {
                ForEach(styles, id: \.self) { style in
                    Button {
                        start(name: "\(style)电台", kind: .style(style)) {
                            await searchCandidates(style + " 歌曲")
                        }
                    } label: {
                        SodaChip(title: style)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var moodSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "心情电台", subtitle: "按现在的心情")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: SodaSpacing.sm)],
                      spacing: SodaSpacing.sm) {
                ForEach(SodaMood.allCases) { mood in
                    Button {
                        start(name: "\(mood.title)电台", kind: .mood(mood)) {
                            await moodCandidates(mood)
                        }
                    } label: {
                        SodaChip(title: mood.title, icon: mood.icon)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func stationCard(_ title: String, _ detail: String,
                             _ icon: String,
                             action: @escaping () -> Void) -> some View {
        return Button(action: action) {
            SodaQuickAction(title: title, detail: detail, icon: icon)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    private func candidates(for kind: StationKind) async -> [Song] {
        switch kind {
        case .mine: return await roamCandidates()
        case .similar: return await similarCandidates()
        case .artist: return await artistCandidates()
        case .album: return await albumCandidates()
        case .style(let style):
            return await searchCandidates(style + " 歌曲")
        case .mood(let mood): return await moodCandidates(mood)
        }
    }

    private func start(name: String, kind: StationKind,
                       candidates: @escaping () async -> [Song]) {
        guard !loading else { return }
        stationGeneration += 1
        let generation = stationGeneration
        stationTask?.cancel()
        loading = true
        message = nil
        stationTask = Task { @MainActor in
            defer {
                if generation == stationGeneration {
                    loading = false
                    stationTask = nil
                }
            }
            let fetched = await candidates()
            guard !Task.isCancelled, generation == stationGeneration else { return }
            let songs = SodaRecommender.rankedSongs(
                feedbackStore.feedback.filterSongs(
                    Soda30Logic.deduped(fetched), now: Date()),
                library: library, artistCap: kind.artistCap)
            guard !Task.isCancelled, generation == stationGeneration else { return }
            loading = false
            stationTask = nil
            guard let first = songs.first else {
                message = "这个电台暂时没找着歌，先播几首再来。"
                return
            }
            if stationName == nil {
                savedQueue = player.queue
                savedCurrent = player.current
            }
            stationName = name
            stationKind = kind
            historyStore.record(stationName: name)
            SodaEventStore.shared.record(.recommendationAccepted,
                                         song: first, detail: name,
                                         source: "radio")
            let window = SodaRadioLogic.refill(queue: [], candidates: songs)
            player.play(first, in: window, source: "radio")
        }
    }

    private func regenerate() {
        guard let name = stationName, !loading else { return }
        batch += 1
        stationGeneration += 1
        let generation = stationGeneration
        let kind = stationKind
        stationTask?.cancel()
        loading = true
        stationTask = Task { @MainActor in
            defer {
                if generation == stationGeneration {
                    loading = false
                    stationTask = nil
                }
            }
            let fetched = await candidates(for: kind)
            guard !Task.isCancelled, generation == stationGeneration else { return }
            let songs = SodaRecommender.rankedSongs(
                feedbackStore.feedback.filterSongs(
                    Soda30Logic.deduped(fetched), now: Date()),
                library: library, artistCap: kind.artistCap)
            guard !Task.isCancelled, generation == stationGeneration else { return }
            loading = false
            stationTask = nil
            guard let first = songs.first else {
                message = "没找着新歌，电台继续播现在的。"
                return
            }
            SodaEventStore.shared.record(.recommendationAccepted,
                                         song: first, detail: name,
                                         source: "radio")
            let window = SodaRadioLogic.refill(queue: [], candidates: songs)
            player.play(first, in: window, source: "radio")
            message = "\(name) 已重新生成。"
        }
    }

    private func exitStation() {
        stationGeneration += 1
        stationTask?.cancel()
        stationTask = nil
        loading = false
        stationName = nil
        if let savedCurrent {
            player.play(savedCurrent, in: savedQueue.isEmpty ? [savedCurrent] : savedQueue)
            message = "已退出电台，恢复原来的队列。"
        } else {
            player.setQueue(savedQueue, source: "radio")
            message = "已退出电台。"
        }
        savedQueue = []
        savedCurrent = nil
    }

    private func refillIfNeeded(force: Bool = false) {
        guard stationName != nil, !loading,
              let current = player.current,
              let index = player.queue.firstIndex(where: { $0.id == current.id }),
              force || SodaRadioLogic.shouldRefill(
                currentIndex: index, queueCount: player.queue.count)
        else { return }
        loading = true
        stationGeneration += 1
        let generation = stationGeneration
        let currentID = current.id
        let kind = stationKind
        stationTask?.cancel()
        stationTask = Task { @MainActor in
            defer {
                if generation == stationGeneration {
                    loading = false
                    stationTask = nil
                }
            }
            batch += 1
            let fetched = await candidates(for: kind)
            guard !Task.isCancelled, generation == stationGeneration,
                  stationName != nil else { return }
            guard player.current?.id == currentID else {
                loading = false
                stationTask = nil
                refillIfNeeded(force: true)
                return
            }
            let songs = SodaRecommender.rankedSongs(
                feedbackStore.feedback.filterSongs(
                    Soda30Logic.deduped(fetched), now: Date()),
                library: library,
                queueIDs: Set(player.queue.map(\.id)),
                artistCap: kind.artistCap)
            guard !Task.isCancelled, generation == stationGeneration else { return }
            guard player.current?.id == currentID else {
                loading = false
                stationTask = nil
                refillIfNeeded(force: true)
                return
            }
            guard let updatedIndex = player.queue.firstIndex(where: { $0.id == currentID })
            else { return }
            // Keep a finite window: drop already-played songs
            // before the current one, then top up.
            let played = Array(player.queue.prefix(updatedIndex))
            let remaining = Array(player.queue.dropFirst(updatedIndex))
            let topped = SodaRadioLogic.refill(queue: remaining, candidates: songs)
            player.setQueue(Array(played.suffix(5)) + topped,
                            source: "radio")
            loading = false
            stationTask = nil
        }
    }

    private func roamCandidates() async -> [Song] {
        let result = await RoamService.recommend(
            stats: library.stats, liked: library.liked,
            recent: library.recent, downloads: library.downloads,
            batch: batch)
        if result.items.isEmpty {
            return Soda30Logic.deduped(library.liked + library.recent)
        }
        return result.items.map(\.song)
    }

    private func similarCandidates() async -> [Song] {
        guard let current = player.current else { return await roamCandidates() }
        let artist = Soda30Logic.primaryArtist(current.artist)
        let page = await SearchService.searchPage(artist, page: batch % 4)
        let songs = Soda30Logic.deduped(page.songs).filter { $0.id != current.id }
        return songs.isEmpty ? await roamCandidates() : songs
    }

    private func artistCandidates() async -> [Song] {
        guard let artist = library.topArtists.first?.0 else {
            return await roamCandidates()
        }
        let page = await SearchService.searchPage(artist, page: batch % 4)
        let songs = Soda30Logic.deduped(page.songs).filter {
            Soda30Logic.normalize($0.artist).contains(Soda30Logic.normalize(artist))
        }
        return songs.isEmpty ? await roamCandidates() : songs
    }

    private func albumCandidates() async -> [Song] {
        guard let current = player.current, !current.album.isEmpty else {
            return await roamCandidates()
        }
        let local = SodaLibraryLogic.allSongs(
            liked: library.liked, recent: library.recent,
            downloads: library.downloads, playlists: library.playlists,
            stats: library.stats)
            .filter { $0.album == current.album }
        if local.count >= 3 { return local }
        let page = await SearchService.searchPage(current.album, page: 0)
        let songs = Soda30Logic.deduped(page.songs)
            .filter { $0.album == current.album }
        return songs.isEmpty ? local + [current] : songs
    }

    private func searchCandidates(_ term: String) async -> [Song] {
        let page = await SearchService.searchPage(term, page: batch % 4)
        return Soda30Logic.deduped(page.songs)
    }

    private func moodCandidates(_ mood: SodaMood) async -> [Song] {
        var songs = mood.localMatches(in: SodaLibraryLogic.allSongs(
            liked: library.liked, recent: library.recent,
            downloads: library.downloads, playlists: library.playlists,
            stats: library.stats))
        for term in mood.searchTerms {
            guard !Task.isCancelled else { break }
            let page = await SearchService.searchPage(term, page: batch % 4)
            guard !Task.isCancelled else { break }
            songs += page.songs
        }
        return Soda30Logic.deduped(songs)
    }
}

// MARK: - Mood

struct SodaMoodView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var prefsStore = SodaMoodPrefsStore.shared
    @State private var route: SodaMood?
    @State private var customRoute: SodaCustomMood?
    @State private var newMoodName = ""
    @State private var newMoodKeyword = ""
    @State private var moodMessage: String?

    private var favouriteMoods: [SodaMood] {
        return prefsStore.prefs.favouriteRawValues
            .compactMap { SodaMood(rawValue: $0) }
    }
    private var historyMoods: [SodaMood] {
        return prefsStore.prefs.historyKeys
            .compactMap { SodaMood(rawValue: $0) }
    }

    private func open(_ mood: SodaMood) {
        route = mood
        prefsStore.recordHistory(key: mood.rawValue)
        SodaEventStore.shared.record(.moodSelected,
                                     detail: mood.rawValue,
                                     source: "mood")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "心情",
                               subtitle: "选一个现在的心情，Soda 从你的资料库和搜索里配歌。")
                if !favouriteMoods.isEmpty {
                    moodRowSection(title: "收藏的心情", moods: favouriteMoods)
                }
                if !historyMoods.isEmpty {
                    moodRowSection(title: "最近选过", moods: historyMoods)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                          spacing: SodaSpacing.md) {
                    ForEach(SodaMood.allCases) { mood in
                        VStack(spacing: SodaSpacing.sm) {
                            Button { open(mood) } label: {
                                SodaQuickAction(title: mood.title, detail: mood.detail,
                                                icon: mood.icon)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button {
                                prefsStore.toggleFavourite(mood)
                            } label: {
                                Label(prefsStore.isFavourite(mood)
                                      ? "已收藏" : "收藏这个心情",
                                      systemImage: prefsStore.isFavourite(mood)
                                      ? "heart.fill" : "heart")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                customSection
                if let moodMessage {
                    Text(moodMessage).font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("心情")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(
            get: { route != nil },
            set: { if !$0 { route = nil } }
        )) {
            if let route {
                SodaMoodDetailView(mood: route)
            } else {
                SodaEmptyState(title: "选个心情", icon: "face.smiling")
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { customRoute != nil },
            set: { if !$0 { customRoute = nil } }
        )) {
            if let customRoute {
                SodaCustomMoodDetailView(mood: customRoute)
            } else {
                SodaEmptyState(title: "选个心情", icon: "face.smiling")
            }
        }
    }

    private func moodRowSection(title: String,
                                moods: [SodaMood]) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SodaSpacing.sm) {
                    ForEach(moods) { mood in
                        Button { open(mood) } label: {
                            SodaChip(title: mood.title, icon: mood.icon)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var customSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "自定义心情",
                              subtitle: "起个名字，再给一个配歌关键词")
            ForEach(prefsStore.prefs.customMoods) { mood in
                HStack(spacing: 12) {
                    Button {
                        customRoute = mood
                        prefsStore.recordHistory(key: "custom:" + mood.id)
                        SodaEventStore.shared.record(
                            .moodSelected, detail: mood.name, source: "mood")
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mood.name).font(.headline)
                                .foregroundStyle(.primary).lineLimit(1)
                            Text("关键词：\(mood.keyword)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button(role: .destructive) {
                        prefsStore.deleteCustom(mood)
                    } label: { Image(systemName: "trash") }
                    .accessibilityLabel("删除 \(mood.name)")
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                 style: .continuous))
            }
            HStack(spacing: SodaSpacing.sm) {
                TextField("心情名", text: $newMoodName)
                    .textFieldStyle(.roundedBorder)
                TextField("关键词", text: $newMoodKeyword)
                    .textFieldStyle(.roundedBorder)
            }
            SodaButton(title: "添加自定义心情", icon: "plus",
                       kind: .secondary) {
                if prefsStore.addCustom(name: newMoodName,
                                        keyword: newMoodKeyword) != nil {
                    newMoodName = ""
                    newMoodKeyword = ""
                    moodMessage = "自定义心情已添加。"
                } else {
                    moodMessage = "名字和关键词都要填。"
                }
            }
        }
    }
}

struct SodaMoodDetailView: View {
    let mood: SodaMood
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @State private var items: [RoamItem] = []
    @State private var loading = false
    @State private var failed = false
    @State private var batch = 0
    @State private var switched: SodaMood?
    @State private var loadGeneration = 0
    @State private var loadTask: Task<Void, Never>?

    private var activeMood: SodaMood { return switched ?? mood }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "心情", title: activeMood.title,
                               subtitle: activeMood.detail)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SodaSpacing.sm) {
                        ForEach(SodaMood.allCases) { other in
                            Button {
                                switched = other
                                SodaMoodPrefsStore.shared
                                    .recordHistory(key: other.rawValue)
                                SodaEventStore.shared.record(
                                    .moodSelected, detail: other.rawValue,
                                    source: "mood")
                                batch += 1
                                items = []
                                load()
                            } label: {
                                SodaChip(title: other.title, icon: other.icon,
                                         selected: activeMood == other)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if loading && items.isEmpty {
                    SodaLoadingState(text: "正在配歌")
                } else if failed && items.isEmpty {
                    SodaErrorState(message: "没配到歌，检查网络后重试。") {
                        batch += 1
                        load()
                    }
                } else {
                    Soda30SongSection(title: "\(activeMood.title)的歌",
                                      subtitle: "先是你资料库里的，再补搜索到的",
                                      items: items, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle(activeMood.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { batch += 1; load() } label: {
                    Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(loading)
            }
        }
        .onAppear { if items.isEmpty { load() } }
        .onDisappear {
            loadGeneration += 1
            loadTask?.cancel()
            loadTask = nil
            loading = false
        }
    }

    private func applyFeedback() {
        items = feedbackStore.feedback.filterItems(items, now: Date())
    }

    private func load() {
        // A newly selected mood supersedes the previous request;
        // never let the earlier mood overwrite the visible page.
        loadGeneration += 1
        let generation = loadGeneration
        let current = activeMood
        loadTask?.cancel()
        loading = true
        failed = false
        loadTask = Task { @MainActor in
            defer {
                if generation == loadGeneration {
                    loading = false
                    loadTask = nil
                }
            }
            let all = SodaLibraryLogic.allSongs(
                liked: library.liked, recent: library.recent,
                downloads: library.downloads, playlists: library.playlists,
                stats: library.stats)
            var collected: [RoamItem] = current.localMatches(in: all).map {
                RoamItem(song: $0, reason: "你资料库里的\(current.title)歌")
            }
            for term in current.searchTerms {
                let page = await SearchService.searchPage(term, page: batch % 4)
                guard !Task.isCancelled, generation == loadGeneration else { return }
                collected += page.songs.map {
                    RoamItem(song: $0, reason: "按「\(current.title)」找到")
                }
            }
            guard !Task.isCancelled, generation == loadGeneration else { return }
            var seen = Set<String>()
            let unique = collected.filter { seen.insert($0.song.id).inserted }
            items = SodaRecommender.ranked(
                unique, library: library,
                queueIDs: Set(player.queue.map(\.id)),
                limit: 50, artistCap: 3)
            applyFeedback()
            failed = items.isEmpty
        }
    }
}
