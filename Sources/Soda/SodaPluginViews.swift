import SwiftUI
import UniformTypeIdentifiers

// Coda 卡片页 + 插件页 + 插件登录（2026-12-22 搬入 Soda）。
// 首页精选：每平台只留私人漫游（QQ 猜你喜欢/汽水推荐等价）+ 每日推荐；
// 汽水听歌模式只留 6 个居中；下面栏目（各平台首页货架）不删，
// Soda 原有栏目保留在卡片页下方。

/// 底部「漫游」页 = Coda 推荐那页：精选卡片 + 汽水模式 + 下面栏目。
/// 首页不放平台登录（用户 2026-12-22 明确不要），登录在「我的」插件页。
struct CodaRecommendView: View {
    @ObservedObject private var registry = SodaPluginRegistry.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                    // 照 Coda 推荐页：顶部只有大标题（导航栏 large title），
                    // 没有 eyebrow 小字、没有说明句，下面直接精选卡片。
                    CodaCardsSection()
                    Color.clear.frame(height: 96)
                }
                .padding(.horizontal, SodaLayout.inset)
                .padding(.top, SodaSpacing.sm)
            }
            .themeBackground()
            .navigationTitle("漫游")
            .navigationBarTitleDisplayMode(.large)
        }
        .onAppear { registry.loadIfNeeded() }
    }

}

struct CodaCardsSection: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var registry = SodaPluginRegistry.shared
    @State private var shelves: [SodaPluginRegistry.HomeShelf] = []
    @State private var loading = false
    @State private var busyCard: String?
    @State private var message: String?
    @State private var dailyList: DailyList?
    // 卡片封面单独拉、单独缓存：不等首页货架全部拉完才出图
    // （build163 实测货架逐平台串行拉，卡片长时间一片红、加载卡慢）。
    @State private var cardCovers: [String: String] =
        UserDefaults.standard.dictionary(forKey: "soda.cardCovers")
            as? [String: String] ?? [:]
    @State private var coversLoading = false
    @State private var showAggregateSettings = false
    @State private var aggregateExcluded: Set<String> =
        Set(UserDefaults.standard.stringArray(
            forKey: "soda.aggregateExcluded") ?? [])
    // 聚合漫游设置（照正常版 Beans/Coda 那页，2026-12-22 用户截图）：
    // 每平台推荐来源（智能漫游/每日推荐）、过滤英文歌开关。
    @State private var aggregateSourceByID: [String: String] =
        UserDefaults.standard.dictionary(
            forKey: "soda.aggregateSourceByID") as? [String: String] ?? [:]
    @AppStorage("soda.roaming.filterEnglish")
    private var roamingFilterEnglish = true
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared

    private struct DailyList: Identifiable {
        let id = UUID(); let title: String; let songs: [Song]
    }

    private var enabled: [SodaPluginRegistry.Platform] {
        registry.platforms.filter { $0.enabled && !$0.isAudioSourceOnly }
    }
    private var hasQishui: Bool { enabled.contains { $0.id == "qishui" } }

    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
            featuredSection
            if !enabled.isEmpty { aggregateRoamingBanner }
            if hasQishui { qishuiModesSection }
            shelvesSection
        }
        // 平台/登录状态变了就重拉（刚登录完回首页不用杀 App）。
        .task(id: enabled.map { $0.id + ":" + ($0.nickname ?? "") }
            .joined(separator: ",")) { await load() }
        .sheet(item: $dailyList) { daily in
            NavigationStack {
                List {
                    Section {
                        HStack(spacing: SodaSpacing.md) {
                            Button {
                                if let first = daily.songs.first {
                                    player.play(first, in: daily.songs)
                                }
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                            }
                            Button {
                                let shuffled = daily.songs.shuffled()
                                if let first = shuffled.first {
                                    player.play(first, in: shuffled)
                                }
                            } label: {
                                Label("随机播放", systemImage: "shuffle")
                            }
                        }
                    }
                    ForEach(daily.songs) { song in
                        SongRow(song: song, list: daily.songs)
                    }
                }
                .navigationTitle(daily.title)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .alert("提示", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func load() async {
        registry.loadIfNeeded()
        await registry.ensureReady()
        loading = true
        coversLoading = true
        defer { loading = false; coversLoading = false }
        // 只拉一遍：各平台货架哪个先回来哪个先上屏，卡片封面
        // 直接用货架首图并缓存。以前货架和卡片封面各拉一遍、
        // 封面拉不到还去拉每日推荐补，同一插件排队重复请求，
        // 全部卡片超慢、汽水直接加载失败（2026-12-22 实测）。
        var byPlatform: [String: [SodaPluginRegistry.HomeShelf]] = [:]
        let order = enabled.map(\.id)
        func apply(_ platformID: String,
                   _ mine: [SodaPluginRegistry.HomeShelf]) {
            byPlatform[platformID] = mine
            shelves = order.flatMap { byPlatform[$0] ?? [] }
            // 漫游卡和每日卡各存一张不同的图（build169 实测两卡
            // 同图）：漫游取货架第一张，每日取另一张不同的，
            // 优先靠后货架的图，两卡一眼能分开。
            var distinct: [String] = []
            for cover in mine.flatMap({ shelf in
                shelf.songs.compactMap(\.cover)
                    + shelf.playlists.compactMap(\.cover)
            }) where !cover.isEmpty && !distinct.contains(cover) {
                distinct.append(cover)
            }
            if let first = distinct.first {
                cardCovers["\(platformID)#roam"] = first
                if let other = distinct.dropFirst().last {
                    cardCovers["\(platformID)#daily"] = other
                } else {
                    cardCovers.removeValue(forKey: "\(platformID)#daily")
                }
                cardCovers.removeValue(forKey: platformID)
                persistCardCovers()
            }
        }
        let all = await registry.homeShelves { platformID, mine in
            apply(platformID, mine)
        }
        // 命中缓存时没有逐平台回调，整批套上。
        if byPlatform.isEmpty {
            for platformID in order {
                apply(platformID, all.filter { $0.platformID == platformID })
            }
        }
    }

    private func persistCardCovers() {
        UserDefaults.standard.set(cardCovers, forKey: "soda.cardCovers")
    }

    // MARK: 精选卡片（漫游 + 每日）

    private var featuredSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "专属精选推荐",
                              subtitle: enabled.isEmpty
                                ? "装了平台插件，这里就出漫游和每日推荐卡片"
                                : nil)
            if enabled.isEmpty {
                NavigationLink { SodaPluginPage() } label: {
                    SodaQuickAction(title: "安装平台插件",
                                    detail: "网易云 / QQ / 酷狗 / 汽水 / 波点…",
                                    icon: "puzzlepiece.extension.fill",
                                    emphasized: true)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SodaSpacing.md) {
                        ForEach(enabled) { platform in
                            roamingCard(platform)
                            dailyCard(platform)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func shelfCovers(_ platformID: String) -> [String] {
        var distinct: [String] = []
        for shelf in shelves where shelf.platformID == platformID {
            for cover in shelf.songs.compactMap(\.cover)
                + shelf.playlists.compactMap(\.cover)
            where !cover.isEmpty && !distinct.contains(cover) {
                distinct.append(cover)
            }
        }
        return distinct
    }

    private func cardCover(_ platformID: String, kind: String) -> String? {
        if let saved = cardCovers["\(platformID)#\(kind)"] {
            return saved
        }
        let distinct = shelfCovers(platformID)
        // 每日卡绝不回退到漫游那张图：没有第二张就先空着等加载，
        // 也不要两卡同图（用户 2026-12-23 两次指出）。
        return kind == "daily" ? distinct.dropFirst().last
            : distinct.first
    }

    /// 点开漫游/每日拉到歌后，把这张卡的图换成这批歌的第一张
    /// （和另一张卡不同），下次进来两卡就是各自真实的图。
    private func updateCardCover(_ platformID: String, kind: String,
                                 songs: [Song]) {
        let otherKind = kind == "daily" ? "roam" : "daily"
        let other = cardCover(platformID, kind: otherKind)
        guard let cover = songs.compactMap(\.cover)
            .first(where: { !$0.isEmpty && $0 != other }) else { return }
        cardCovers["\(platformID)#\(kind)"] = cover
        persistCardCovers()
    }

    // 照 Coda FeaturedCard：250×334 竖长卡，封面在上、下沿融进文字区，
    // 左上角平台名，底部 caption + 标题 + 说明。
    private func bigCard(title: String, caption: String, detail: String,
                         platformName: String, cover: String?,
                         busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                ZStack(alignment: .top) {
                    sodaColor
                    if let cover, !cover.isEmpty {
                        CoverImage(cover: cover)
                            .frame(width: 125, height: 125)
                            .clipped().blur(radius: 10, opaque: true)
                            .scaleEffect(x: 2.3, y: -2.3)
                            .frame(width: 250, height: 250)
                            .offset(y: 165)
                        CoverImage(cover: cover)
                            .frame(width: 250, height: 250)
                            .clipped()
                            .mask {
                                LinearGradient(stops: [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: 0.78),
                                    .init(color: .clear, location: 1)],
                                    startPoint: .top, endPoint: .bottom)
                            }
                    }
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0.55),
                        .init(color: .black.opacity(0.42), location: 1)],
                        startPoint: .top, endPoint: .bottom)
                }
                .frame(width: 250, height: 334, alignment: .top)
                VStack(alignment: .leading, spacing: 4) {
                    Text(caption).font(.system(size: 13)).opacity(0.9).lineLimit(1)
                    Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 14)).opacity(0.95).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SodaSpacing.lg)
                .padding(.bottom, SodaSpacing.lg)
                if cover == nil && coversLoading {
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("正在加载…").font(.system(size: 13))
                    }
                    .frame(width: 250, height: 334)
                }
                if busy {
                    ProgressView().tint(.white)
                        .frame(width: 250, height: 334)
                        .background(.black.opacity(0.25))
                }
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 14, weight: .bold))
                    Text(platformName)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }
                .shadow(color: .black.opacity(0.45), radius: 4)
                .padding(.top, 17).padding(.leading, SodaSpacing.lg)
            }
            .foregroundStyle(.white)
            .frame(width: 250, height: 334)
            .clipShape(RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
            .contentShape(RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func roamingTitle(_ platform: SodaPluginRegistry.Platform) -> String {
        switch platform.id {
        case "qq": return "猜你喜欢"
        case "qishui": return "汽水推荐"
        default: return "私人漫游"
        }
    }

    private func roamingCard(_ platform: SodaPluginRegistry.Platform) -> some View {
        bigCard(title: roamingTitle(platform), caption: "连续推荐",
                detail: "点开直接播", platformName: platform.shortName,
                cover: cardCover(platform.id, kind: "roam"),
                busy: busyCard == "roam-\(platform.id)") {
            guard busyCard == nil else { return }
            busyCard = "roam-\(platform.id)"
            Task {
                let songs = feedbackStore.feedback.filterSongs(
                    await registry.roamingSongs(platformID: platform.id),
                    now: Date())
                busyCard = nil
                updateCardCover(platform.id, kind: "roam", songs: songs)
                if let first = songs.first {
                    player.play(first, in: songs)
                } else {
                    message = platform.nickname == nil ? "\(platform.name)还没登录，去「我的」→ 插件里登录后再点" : "\(platform.name)漫游没拉到歌，稍后再点一次；一直这样把截图发我"
                }
            }
        }
    }

    private func dailyCard(_ platform: SodaPluginRegistry.Platform) -> some View {
        bigCard(title: "每日推荐", caption: "每天更新",
                detail: "进列表挑歌", platformName: platform.shortName,
                cover: cardCover(platform.id, kind: "daily"),
                busy: busyCard == "daily-\(platform.id)") {
            guard busyCard == nil else { return }
            busyCard = "daily-\(platform.id)"
            Task {
                let songs = await registry.dailySongs(platformID: platform.id)
                busyCard = nil
                updateCardCover(platform.id, kind: "daily", songs: songs)
                if songs.isEmpty {
                    message = platform.nickname == nil ? "\(platform.name)还没登录，去「我的」→ 插件里登录后再点" : "\(platform.name)每日推荐没拉到歌，稍后再点一次；一直这样把截图发我"
                } else {
                    dailyList = DailyList(title: "\(platform.shortName)每日推荐", songs: songs)
                }
            }
        }
    }

    // MARK: 跨平台聚合漫游（照 Coda 精选卡片下面那条横幅）
    // 点开把各启用平台的漫游并行拉回来，去重后按平台顺序交错连播；
    // 平台范围和顺序跟插件页的启用/拖动排序走，不另设配置。

    /// 聚合漫游纳入的平台：启用且没在设置页关掉，顺序跟插件页排序走。
    private var aggregatePlatforms: [SodaPluginRegistry.Platform] {
        enabled.filter { !aggregateExcluded.contains($0.id) }
    }

    /// append=false 立即开始/换一批（替换队列），true 续播一批
    /// （追加到当前队列后面，不打断正在播的歌）。每平台按设置页
    /// 选的推荐来源取歌：智能漫游走漫游流，每日推荐走每日。
    private func startAggregateRoaming(append: Bool = false) {
        guard busyCard == nil else { return }
        let platforms = aggregatePlatforms
        guard !platforms.isEmpty else {
            message = "聚合漫游的平台都关了，点最右边按钮打开至少一个"
            return
        }
        let sourceByID = aggregateSourceByID
        let feedback = feedbackStore.feedback
        busyCard = "aggregate-roam"
        Task {
            // build177: 先到先播。原来等全部平台拉完、交错完
            // 才出声，一个平台慢（补歌链逐个拉歌单）整条聚合
            // 漫游就卡在转圈。改成哪个平台先回来先播，后回来
            // 的交错插进还没播的队列；单平台 12 秒超时放弃
            // 这一批（registry.aggregateSongs）。音质不动。
            var seen = Set<String>()
            var started = false
            var appendedCount = 0
            func key(_ song: Song) -> String {
                song.name.lowercased() + "|" + song.artist.lowercased()
            }
            func freshBatch(_ songs: [Song]) -> [Song] {
                var batch: [Song] = []
                for song in songs where seen.insert(key(song)).inserted {
                    batch.append(song)
                }
                // 不喜欢的歌不进聚合漫游（设置页可清除记录）。
                return feedback.filterSongs(batch, now: Date())
            }
            await withTaskGroup(of: [Song].self) { group in
                for platform in platforms {
                    group.addTask { @MainActor in
                        await registry.aggregateSongs(
                            platformID: platform.id,
                            daily: sourceByID[platform.id] == "daily")
                    }
                }
                for await songs in group {
                    let batch = freshBatch(songs)
                    guard !batch.isEmpty else { continue }
                    if append {
                        let existing = Set(player.queue.map(key))
                        let extra = batch.filter {
                            !existing.contains(key($0))
                        }
                        guard !extra.isEmpty else { continue }
                        player.setQueue(player.queue + extra,
                                        source: "aggregate-roam")
                        appendedCount += extra.count
                    } else if !started {
                        started = true
                        busyCard = nil
                        showAggregateSettings = false
                        if let first = batch.first {
                            player.play(first, in: batch,
                                        source: "aggregate-roam")
                        }
                    } else if player.playbackContext.source
                                == "aggregate-roam",
                              player.queue.count < 90 {
                        // 后到平台的歌交错插进未播部分，保持
                        // 跨平台混播，不打断正在播的这首。
                        let existing = Set(player.queue.map(key))
                        let extra = batch.filter {
                            !existing.contains(key($0))
                        }
                        guard !extra.isEmpty else { continue }
                        let currentIndex = player.queue.firstIndex {
                            $0.id == player.current?.id
                        } ?? -1
                        let played = Array(
                            player.queue.prefix(currentIndex + 1))
                        var upcoming = Array(
                            player.queue.dropFirst(currentIndex + 1))
                        var merged: [Song] = []
                        var i = 0
                        while i < upcoming.count || i < extra.count {
                            if i < upcoming.count {
                                merged.append(upcoming[i])
                            }
                            if i < extra.count {
                                merged.append(extra[i])
                            }
                            i += 1
                        }
                        upcoming = Array(merged.prefix(90 - played.count))
                        player.setQueue(played + upcoming,
                                        source: "aggregate-roam")
                    }
                }
            }
            busyCard = nil
            if append {
                message = appendedCount > 0
                    ? "已续播一批 \(appendedCount) 首"
                    : "这一批和队列里重复了，再点一次续播"
            } else if !started {
                message = "聚合漫游没拉到歌，先确认各平台插件已登录再试"
            }
        }
    }

    private func aggregateSourceTitle(_ platformID: String) -> String {
        aggregateSourceByID[platformID] == "daily"
            ? "每日推荐" : "智能漫游（推荐）"
    }

    private func saveAggregateSettings() {
        UserDefaults.standard.set(
            Array(aggregateExcluded), forKey: "soda.aggregateExcluded")
        UserDefaults.standard.set(
            aggregateSourceByID, forKey: "soda.aggregateSourceByID")
    }

    // 照 Coda：点横幅主体直接播放，最右边按钮进设置页。
    private var aggregateRoamingBanner: some View {
        HStack(spacing: 0) {
            Button { startAggregateRoaming() } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(
                                colors: [sodaColor, Color.purple.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing))
                            .frame(width: 44, height: 44)
                        if busyCard == "aggregate-roam" {
                            ProgressView().tint(.white).scaleEffect(0.85)
                        } else {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("跨平台聚合漫游")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text(aggregatePlatforms.isEmpty
                             ? "平台都关了，点右边按钮打开"
                             : "融合 \(aggregatePlatforms.map(\.shortName).joined(separator: "/")) 推荐池，去重交错连播")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.leading, 14)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busyCard == "aggregate-roam")

            Button { showAggregateSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 48)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("聚合漫游设置")
        }
        .background(Color.primary.opacity(0.055),
                    in: RoundedRectangle(cornerRadius: 16,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
        }
        .sheet(isPresented: $showAggregateSettings) {
            aggregateSettingsSheet
        }
    }

    // 聚合漫游设置页照正常版（Beans/Coda）：不只是平台开关，还有
    // 立即开始/续播一批、过滤英文歌、不喜欢记录、换一批、每平台
    // 登录状态与推荐来源（2026-12-22 用户截图指出只有开关）。
    private var aggregateSettingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("把所有已启用音乐平台的私人 FM、每日推荐与猜你喜欢自动去重混合，一键开启全平台随机电台。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            Button { startAggregateRoaming() } label: {
                                HStack(spacing: 8) {
                                    if busyCard == "aggregate-roam" {
                                        ProgressView().tint(.white)
                                    } else {
                                        Image(systemName: "play.fill")
                                    }
                                    Text(busyCard == "aggregate-roam"
                                         ? "正在开启…" : "立即开始聚合漫游")
                                        .font(.headline)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(sodaColor, in: RoundedRectangle(
                                    cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(busyCard == "aggregate-roam"
                                      || aggregatePlatforms.isEmpty)

                            Button {
                                startAggregateRoaming(append: true)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "plus.circle")
                                    Text("续播一批").font(.headline)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 15)
                                .background(Color.primary.opacity(0.08),
                                            in: RoundedRectangle(
                                                cornerRadius: 14,
                                                style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(busyCard == "aggregate-roam"
                                      || aggregatePlatforms.isEmpty)
                        }
                    }
                    .padding(16)
                    .background(Color.primary.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 20,
                                                     style: .continuous))

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $roamingFilterEnglish) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("漫游过滤英文歌")
                                Text("开启后各平台漫游和聚合漫游只推中文歌")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(sodaColor)
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("不喜欢的歌：\(feedbackStore.dislikedCount) 首")
                                Text("播放页更多菜单点「不喜欢这首」，漫游少推")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("清除记录") {
                                feedbackStore.clearDisliked()
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(sodaColor)
                            .disabled(feedbackStore.dislikedCount == 0)
                        }
                        Divider()
                        Button { startAggregateRoaming() } label: {
                            HStack(spacing: 8) {
                                Image(systemName:
                                        "arrow.triangle.2.circlepath")
                                Text("换一批重新漫游")
                                    .font(.subheadline.weight(.bold))
                            }
                            .foregroundStyle(sodaColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(sodaColor.opacity(0.10),
                                        in: RoundedRectangle(
                                            cornerRadius: 12,
                                            style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(busyCard == "aggregate-roam"
                                  || aggregatePlatforms.isEmpty)
                    }
                    .padding(16)
                    .background(Color.primary.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 20,
                                                     style: .continuous))

                    Text("参与漫游的平台与模式")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.secondary)

                    VStack(spacing: 0) {
                        ForEach(Array(enabled.enumerated()),
                                id: \.element.id) { index, platform in
                            aggregatePlatformRow(platform)
                            if index < enabled.count - 1 {
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                    .background(Color.primary.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 20,
                                                     style: .continuous))

                    Text("顺序跟插件页拖动排序走；关掉的平台不进聚合漫游。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("跨平台聚合漫游")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { showAggregateSettings = false }
                        .foregroundStyle(sodaColor)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func aggregatePlatformRow(
        _ platform: SodaPluginRegistry.Platform
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(platform.name).font(.headline)
                    Text(platform.nickname == nil ? "未登录" : "已登录")
                        .font(.subheadline)
                        .foregroundStyle(platform.nickname == nil
                                         ? Color.secondary : Color.green)
                }
                Text("推荐来源")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { !aggregateExcluded.contains(platform.id) },
                    set: { on in
                        if on {
                            aggregateExcluded.remove(platform.id)
                        } else {
                            aggregateExcluded.insert(platform.id)
                        }
                        saveAggregateSettings()
                    }))
                .labelsHidden()
                .tint(sodaColor)
                Menu {
                    Button {
                        aggregateSourceByID[platform.id] = "smart"
                        saveAggregateSettings()
                    } label: {
                        if aggregateSourceByID[platform.id] != "daily" {
                            Label("智能漫游（推荐）",
                                  systemImage: "checkmark")
                        } else {
                            Text("智能漫游（推荐）")
                        }
                    }
                    Button {
                        aggregateSourceByID[platform.id] = "daily"
                        saveAggregateSettings()
                    } label: {
                        if aggregateSourceByID[platform.id] == "daily" {
                            Label("每日推荐", systemImage: "checkmark")
                        } else {
                            Text("每日推荐")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(aggregateSourceTitle(platform.id))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(sodaColor)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: 汽水听歌模式（只留 6 个，居中 3×2，随封面变色）

    private var qishuiModesSection: some View {
        let modes: [(String, String)] = [
            ("默认推荐", "sparkles"), ("失恋必听", "heart.slash"),
            ("熟悉模式", "person.crop.circle"), ("深夜 emo", "moon.stars"),
            ("沉浸 0.8X", "waveform"), ("抖音漫游", "music.note"),
        ]
        return VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "汽水听歌模式", subtitle: "点一个直接播")
            // 封面只作背景层（.background），不参与定高；否则方形封面会把
            // 整个区块撑成正方形，按钮挤在中间、上下大片空白（build 154 实测）。
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(),
                        spacing: SodaSpacing.md), count: 3),
                    spacing: SodaSpacing.md) {
                    ForEach(modes, id: \.0) { mode in
                        Button {
                            guard busyCard == nil else { return }
                            busyCard = "mode-\(mode.0)"
                            Task {
                                let songs = await registry.roamingSongs(platformID: "qishui")
                                busyCard = nil
                                if let first = songs.first {
                                    player.play(first, in: songs.shuffled())
                                } else {
                                    message = "汽水模式没拉到歌，先确认汽水插件已登录"
                                }
                            }
                        } label: {
                            VStack(spacing: 6) {
                                if busyCard == "mode-\(mode.0)" {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: mode.1)
                                        .font(.title3.weight(.semibold))
                                }
                                Text(mode.0).font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 62)
                            .background(.white.opacity(0.18),
                                        in: RoundedRectangle(
                                            cornerRadius: SodaRadius.card,
                                            style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            .padding(SodaSpacing.lg)
            .frame(maxWidth: .infinity)
            .background {
                // 随正在播的封面变色：封面图必须按区块尺寸铺满再模糊，
                // 不定尺寸时背景层只剩一片灰、切歌也不变（build156 实测）。
                // .id(cover) 让切歌时整层重建、立刻换色。
                GeometryReader { geo in
                    ZStack {
                        if let cover = player.current?.cover, !cover.isEmpty {
                            CoverImage(cover: cover)
                                .frame(width: geo.size.width,
                                       height: geo.size.height)
                                .clipped()
                                .blur(radius: 24)
                                .id(cover)
                        } else {
                            LinearGradient(colors: [sodaColor, sodaColor.opacity(0.5)],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing)
                        }
                        Color.black.opacity(0.15)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .animation(.easeInOut(duration: 0.35),
                       value: player.current?.cover)
            .clipShape(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        }
    }

    // MARK: 下面栏目（各平台首页货架，不删）

    private var shelvesSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
            if loading && shelves.isEmpty && !enabled.isEmpty {
                HStack(spacing: SodaSpacing.sm) {
                    ProgressView()
                    Text("正在拉各平台栏目…").font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(shelves) { shelf in
                VStack(alignment: .leading, spacing: SodaSpacing.md) {
                    SodaSectionHeader(title: shelf.title,
                                      subtitle: shelf.platformName)
                    if !shelf.songs.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: SodaSpacing.md) {
                                ForEach(shelf.songs.prefix(30)) { song in
                                    Button { player.play(song, in: shelf.songs) } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            if let cover = song.cover,
                                               let url = URL(string: cover) {
                                                CoverImage(cover: cover)
                                                    .frame(width: 110, height: 110)
                                                    .clipShape(RoundedRectangle(
                                                        cornerRadius: SodaRadius.card,
                                                        style: .continuous))
                                            } else {
                                                RoundedRectangle(
                                                    cornerRadius: SodaRadius.card,
                                                    style: .continuous)
                                                    .fill(Color.primary.opacity(0.06))
                                                    .frame(width: 110, height: 110)
                                                    .overlay {
                                                        Image(systemName: "music.note")
                                                            .foregroundStyle(.secondary)
                                                    }
                                            }
                                            Text(song.name).font(.subheadline.weight(.medium))
                                                .lineLimit(1)
                                            Text(song.artist).font(.caption)
                                                .foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        .frame(width: 110, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    if !shelf.playlists.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: SodaSpacing.md) {
                                ForEach(shelf.playlists.prefix(30)) { playlist in
                                    NavigationLink {
                                        PluginPlaylistPage(playlist: playlist)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            if let cover = playlist.cover,
                                               let url = URL(string: cover) {
                                                CoverImage(cover: cover)
                                                    .frame(width: 110, height: 110)
                                                    .clipShape(RoundedRectangle(
                                                        cornerRadius: SodaRadius.card,
                                                        style: .continuous))
                                            } else {
                                                RoundedRectangle(
                                                    cornerRadius: SodaRadius.card,
                                                    style: .continuous)
                                                    .fill(Color.primary.opacity(0.06))
                                                    .frame(width: 110, height: 110)
                                                    .overlay {
                                                        Image(systemName: "music.note.list")
                                                            .foregroundStyle(.secondary)
                                                    }
                                            }
                                            Text(playlist.title)
                                                .font(.subheadline.weight(.medium))
                                                .lineLimit(2)
                                        }
                                        .frame(width: 110, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }
}

struct PluginPlaylistPage: View {
    let playlist: SodaPluginRegistry.HomePlaylist
    @EnvironmentObject var player: Player
    @State private var songs: [Song] = []
    @State private var loading = true

    var body: some View {
        List {
            if !songs.isEmpty {
                Section {
                    HStack(spacing: SodaSpacing.md) {
                        Button {
                            if let first = songs.first { player.play(first, in: songs) }
                        } label: { Label("播放全部", systemImage: "play.fill") }
                        Button {
                            let shuffled = songs.shuffled()
                            if let first = shuffled.first {
                                player.play(first, in: shuffled)
                            }
                        } label: { Label("随机播放", systemImage: "shuffle") }
                    }
                }
                ForEach(songs) { song in SongRow(song: song, list: songs) }
            } else if loading {
                HStack { ProgressView(); Text("正在加载…") }
            } else {
                Text("没拉到歌曲，先确认插件已登录").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            songs = await SodaPluginRegistry.shared.playlistSongs(playlist)
            loading = false
        }
    }
}

// MARK: - 插件页（已安装 + 从文件/网址/插件源安装）

struct SodaPluginPage: View {
    @ObservedObject private var registry = SodaPluginRegistry.shared
    @ObservedObject private var lxStore = LXSourceStore.shared
    @State private var showFilePicker = false
    @State private var showLXFilePicker = false
    @State private var installURLText = ""
    @State private var lxURLText = ""
    @State private var status: String?
    @State private var loginPlatform: SodaPluginRegistry.Platform?

    var body: some View {
        List {
            Section {
                Text("平台顺序：点右上角「编辑」后拖动排序（或长按拖动），首页卡片跟着变")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("已安装平台插件") {
                if registry.platforms.filter({ !$0.isAudioSourceOnly }).isEmpty {
                    Text("还没装平台插件，从下面插件源装").foregroundStyle(.secondary)
                }
                ForEach(registry.platforms.filter { !$0.isAudioSourceOnly }) { platform in
                    HStack(spacing: SodaSpacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(platform.name).font(.headline)
                            Text(platform.nickname.map { "已登录：\($0)" }
                                 ?? (platform.runtimeReady ? "未登录，点右边登录"
                                     : (platform.runtimeError ?? "插件启动中…")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { platform.enabled },
                            set: { registry.setEnabled($0, platformID: platform.id) }))
                            .labelsHidden()
                        Button(platform.nickname == nil ? "登录" : "账号") {
                            loginPlatform = platform
                        }
                        .buttonStyle(.bordered)
                    }
                    .swipeActions {
                        Button("卸载", role: .destructive) {
                            registry.uninstall(pluginID: platform.pluginID)
                        }
                    }
                }
                .onMove { from, to in
                    registry.movePlatforms(
                        visible: registry.platforms.filter { !$0.isAudioSourceOnly },
                        fromOffsets: from, toOffset: to)
                }
            }
            Section("音源插件（只解析播放，不用登录）") {
                if registry.platforms.filter(\.isAudioSourceOnly).isEmpty {
                    Text("还没装音源插件，从下面插件源装（如映匣）").foregroundStyle(.secondary)
                }
                ForEach(registry.platforms.filter(\.isAudioSourceOnly)) { platform in
                    HStack(spacing: SodaSpacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(platform.name).font(.headline)
                            Text(platform.runtimeReady
                                 ? "已启用：平台/原生拿不到流时兜底解析"
                                 : (platform.runtimeError ?? "插件启动中…"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { platform.enabled },
                            set: { registry.setEnabled($0, platformID: platform.id) }))
                            .labelsHidden()
                    }
                    .swipeActions {
                        Button("卸载", role: .destructive) {
                            registry.uninstall(pluginID: platform.pluginID)
                        }
                    }
                }
            }
            Section("LX 音源（落雪，只解析播放，不用登录）") {
                if lxStore.sources.isEmpty {
                    Text("还没加 LX 音源，粘贴音源网址或选 .js 文件添加")
                        .foregroundStyle(.secondary)
                }
                ForEach(lxStore.sources) { source in
                    HStack(spacing: SodaSpacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name).font(.headline)
                            Text(source.loadError
                                 ?? "已启用：拿不到流时最高档兜底解析")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { source.enabled },
                            set: { lxStore.setEnabled($0, id: source.id) }))
                            .labelsHidden()
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            lxStore.remove(id: source.id)
                        }
                    }
                }
                HStack {
                    TextField("LX 音源网址 .js", text: $lxURLText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("添加") { installLXFromURL() }
                        .disabled(lxURLText.trimmingCharacters(
                            in: .whitespaces).isEmpty)
                }
                Button { showLXFilePicker = true } label: {
                    Label("从文件添加 LX 音源", systemImage: "doc.badge.plus")
                }
            }
            Section("安装插件") {
                Button { showFilePicker = true } label: {
                    Label("从文件安装", systemImage: "folder")
                }
                HStack {
                    TextField("插件网址 .codaplugin", text: $installURLText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("安装") { installFromURL() }
                        .disabled(installURLText.trimmingCharacters(
                            in: .whitespaces).isEmpty)
                }
                NavigationLink { SodaPluginSourcePage() } label: {
                    Label("插件源", systemImage: "shippingbox")
                }
            }
            if let status {
                Section { Text(status).font(.subheadline) }
            }
        }
        .navigationTitle("插件 / 登录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
                .onAppear {
            registry.loadIfNeeded()
            lxStore.loadIfNeeded()
        }
        .sheet(isPresented: $showLXFilePicker) {
            PluginDocumentPicker { url in
                showLXFilePicker = false
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let script = try String(contentsOf: url, encoding: .utf8)
                    let name = try lxStore.install(script: script)
                    status = "已添加 LX 音源：\(name)"
                } catch {
                    status = "添加失败：\(error.localizedDescription)"
                }
            } onCancel: { showLXFilePicker = false }
        }
        .sheet(isPresented: $showFilePicker) {
            PluginDocumentPicker { url in
                showFilePicker = false
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let name = try registry.installPackage(data: Data(contentsOf: url))
                    status = "已安装：\(name)"
                } catch {
                    status = "安装失败：\(error.localizedDescription)"
                }
            } onCancel: { showFilePicker = false }
        }
        .sheet(item: $loginPlatform) { platform in
            SodaPluginLoginSheet(platform: platform)
        }
    }

    private func installLXFromURL() {
        let text = lxURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme?.hasPrefix("http") == true else {
            status = "LX 音源网址不对"
            return
        }
        status = "正在下载 LX 音源…"
        Task {
            do {
                let name = try await lxStore.install(from: url)
                status = "已添加 LX 音源：\(name)"
                lxURLText = ""
            } catch {
                status = "添加失败：\(error.localizedDescription)"
            }
        }
    }

    private func installFromURL() {
        let text = installURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme?.hasPrefix("http") == true else {
            status = "网址不对"
            return
        }
        status = "正在下载安装…"
        Task {
            do {
                let name = try await SodaPluginStore.install(from: url)
                status = "已安装：\(name)"
            } catch {
                status = "安装失败：\(error.localizedDescription)"
            }
        }
    }
}

struct SodaPluginSourcePage: View {
    @ObservedObject private var registry = SodaPluginRegistry.shared
    @State private var entries: [SodaPluginSourceEntry] = []
    @State private var loading = false
    @State private var installingID: String?
    @State private var status: String?
    @AppStorage("soda.pluginSourceURL")
    private var sourceURLText = SodaPluginStore.defaultSourceURL

    var body: some View {
        List {
            if let status { Section { Text(status).font(.subheadline) } }
            Section("锅小洋的 coda 插件源") {
                if loading && entries.isEmpty {
                    HStack { ProgressView(); Text("正在加载插件源…") }
                }
                ForEach(entries) { entry in
                    HStack(spacing: SodaSpacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).font(.headline)
                            Text([entry.version, entry.description]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        if installingID == entry.id {
                            ProgressView()
                        } else {
                            Button(stateText(entry)) { install(entry) }
                                .buttonStyle(.bordered)
                                .disabled(isCurrent(entry))
                        }
                    }
                }
            }
        }
        .navigationTitle("插件源")
        .navigationBarTitleDisplayMode(.inline)
        .task { if entries.isEmpty { await load() } }
        .refreshable { await load() }
    }

    private func installedVersion(_ entry: SodaPluginSourceEntry) -> String? {
        registry.platforms.first {
            $0.pluginID == entry.id || $0.id == entry.id
        }?.pluginVersion
    }
    private func isCurrent(_ entry: SodaPluginSourceEntry) -> Bool {
        guard let installed = installedVersion(entry) else { return false }
        guard let a = SemanticVersion(installed), let b = SemanticVersion(entry.version)
        else { return installed == entry.version }
        return a >= b
    }
    private func stateText(_ entry: SodaPluginSourceEntry) -> String {
        guard let installed = installedVersion(entry) else { return "安装" }
        if let a = SemanticVersion(installed), let b = SemanticVersion(entry.version),
           b > a { return "更新" }
        return "已安装"
    }

    private func load() async {
        guard let url = URL(string: sourceURLText.trimmingCharacters(
            in: .whitespacesAndNewlines)) else { return }
        loading = true
        defer { loading = false }
        do {
            entries = try await SodaPluginStore.fetchSourceEntries(from: url)
            if entries.isEmpty { status = "插件源里没有可安装的平台插件" }
        } catch {
            status = "加载失败：\(error.localizedDescription)，下拉重试"
        }
    }

    private func install(_ entry: SodaPluginSourceEntry) {
        guard let url = URL(string: entry.url) else { return }
        installingID = entry.id
        Task {
            defer { installingID = nil }
            do {
                let name = try await SodaPluginStore.install(
                    from: url, expectedSHA256: entry.sha256)
                status = "已安装：\(name)，平台插件回上一页登录，音源插件装好就能兜底"
            } catch {
                status = "安装失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - 插件登录（扫码 / 网页 / 短信）

struct SodaPluginLoginSheet: View {
    let platform: SodaPluginRegistry.Platform
    @ObservedObject private var registry = SodaPluginRegistry.shared
    @ObservedObject private var pluginInterface = PluginInterface.shared
    @Environment(\.dismiss) private var dismiss
    @State private var qr: SodaPluginRegistry.QRCode?
    @State private var status = "正在准备登录…"
    @State private var phone = ""
    @State private var code = ""
    @State private var busy = false
    @State private var pollTask: Task<Void, Never>?
    @State private var qrChannelID: String?

    private var live: SodaPluginRegistry.Platform {
        registry.platform(id: platform.id) ?? platform
    }

    var body: some View {
        NavigationStack {
            Form {
                // 咪咕扫码实测老是 TV 失败（插件只有一个扫码渠道，
                // 没有别的渠道可切），短信验证码放最前面推荐用。
                if live.id == "migu", live.nickname == nil {
                    smsSection
                    qrSection
                } else {
                    qrSection
                    smsSection
                }
            }
            .navigationTitle("\(platform.name)登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                if live.nickname == nil, live.id == "migu" {
                    status = "先用上面短信验证码登录；想扫码点下面「扫码登录」生成二维码"
                } else if live.nickname == nil, registry.hasAuth(live, "createQr") {
                    startQR()
                } else if live.nickname == nil {
                    status = "选下面的方式登录"
                }
            }
            .onDisappear {
                pollTask?.cancel()
                if let qr { registry.cancelQR(live, key: qr.key) }
            }
            // 发验证码/验证码登录时平台弹的验证网页、网页登录页，
            // 必须由登录页自己呈现，根层 sheet 弹不过来。
            .sheet(item: Binding(
                get: { pluginInterface.webSession.flatMap { $0.isOverSignIn ? $0 : nil } },
                set: { if $0 == nil, pluginInterface.webSession?.isOverSignIn == true {
                    pluginInterface.webSession?.cancel() } })) { session in
                PluginWebSessionView(session: session)
                    .interactiveDismissDisabled()
            }
            .sheet(item: Binding(
                get: { pluginInterface.page },
                set: { if $0 == nil { pluginInterface.page?.dismiss() } })) { page in
                PluginWebPageView(page: page)
                    .interactiveDismissDisabled()
            }
        }
    }

    @ViewBuilder
    private var qrSection: some View {
            Section(platform.name) {
                if let nickname = live.nickname {
                    LabeledContent("已登录", value: nickname)
                    Button("退出登录", role: .destructive) {
                        Task { await registry.logout(live); dismiss() }
                    }
                } else {
                    if let image = qr?.image {
                        Image(uiImage: image)
                            .interpolation(.none).resizable().scaledToFit()
                            .frame(width: 220, height: 220)
                            .frame(maxWidth: .infinity)
                    }
                    Text(status).font(.subheadline).foregroundStyle(.secondary)
                        if live.id == "migu" {
                            Text("咪咕扫码只能用咪咕音乐 App「我的 → 扫一扫」，微信或咪咕视频扫会显示 TV 失败；同一台手机先截屏，再在咪咕音乐扫一扫里从相册识别。还不行就用上面的短信验证码。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    // 多个扫码渠道时能切换（咪咕有 TV 渠道，用 App 扫会失败）。
                    let channels = registry.qrChannels(live)
                    if channels.count > 1 {
                        Picker("扫码方式", selection: Binding(
                            get: { qrChannelID
                                ?? registry.defaultQRChannel(live)?.id
                                ?? channels[0].id },
                            set: { qrChannelID = $0; startQR() })) {
                            ForEach(channels) { channel in
                                Text(channel.name).tag(channel.id)
                            }
                        }
                    }
                    if registry.hasAuth(live, "createQr") {
                        Button(qr == nil ? "扫码登录" : "刷新二维码") { startQR() }
                            .disabled(busy)
                    }
                    if registry.hasAuth(live, "webLogin") {
                        Button("网页登录") {
                            busy = true; status = "正在打开登录页…"
                            Task {
                                do {
                                    try await registry.webLogin(live)
                                    status = "登录成功"; dismiss()
                                } catch {
                                    status = "登录失败：\(error.localizedDescription)"
                                }
                                busy = false
                            }
                        }.disabled(busy)
                    }
                }
            }
    }

    @ViewBuilder
    private var smsSection: some View {
            if live.nickname == nil, registry.hasAuth(live, "sendSmsCode") {
                Section(live.id == "migu" ? "手机号验证码（推荐，扫码老失败就用这个）" : "手机号验证码") {
                    TextField("手机号", text: $phone)
                        .keyboardType(.phonePad)
                    HStack {
                        TextField("验证码", text: $code)
                            .keyboardType(.numberPad)
                        Button("发验证码") {
                            busy = true
                            Task {
                                do {
                                    try await registry.sendSMSCode(live, phone: phone)
                                    status = "验证码已发"
                                } catch {
                                    status = "发送失败：\(error.localizedDescription)"
                                }
                                busy = false
                            }
                        }.disabled(busy || phone.isEmpty)
                    }
                    Button("验证码登录") {
                        busy = true
                        Task {
                            do {
                                try await registry.smsLogin(
                                    live, phone: phone, code: code)
                                status = "登录成功"; dismiss()
                            } catch {
                                status = "登录失败：\(error.localizedDescription)"
                            }
                            busy = false
                        }
                    }.disabled(busy || phone.isEmpty || code.isEmpty)
                }
            }
    }

    private func startQR() {
        pollTask?.cancel()
        busy = true; status = "正在生成二维码…"
        Task {
            do {
                let created = try await registry.createQR(live, channelID: qrChannelID)
                qr = created; status = created.prompt; busy = false
                pollTask = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard !Task.isCancelled else { return }
                        do {
                            switch try await registry.checkQR(live, key: created.key) {
                            case .waiting: break
                            case .scanned: status = "已扫码，在手机上确认登录"
                            case .expired: status = "二维码过期，点刷新"; return
                            case .confirmed: status = "登录成功"; dismiss(); return
                            case .error(let message):
                                status = message.contains("tv") || message.contains("TV")
                                    ? "扫码失败（TV 通道）：先去插件源把咪咕插件更新到最新，再回来扫；或用下面短信验证码登录"
                                    : message
                                return
                            }
                        } catch {
                            status = "检查登录失败：\(error.localizedDescription)"
                            return
                        }
                    }
                }
            } catch {
                status = "二维码生成失败：\(error.localizedDescription)"
                busy = false
            }
        }
    }
}

private struct PluginDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController,
                                context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: PluginDocumentPicker
        init(_ parent: PluginDocumentPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { parent.onPick(url) }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
