import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var network = NetworkMonitor.shared
    @ObservedObject private var themeStore = ThemeStore.shared
    @AppStorage("offlineMode") private var offlineMode = false
    private var offline: Bool { offlineMode || network.isOffline }
    @State private var showPlayer = false
    @State private var selectedTab = 0
    @AppStorage("soda.onboardingDone") private var onboardingDone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showOnboarding = false
    var body: some View {
        tabInterface
        .modifier(PluginInterfaceHost())
        .background { ThemeBackground() }
        .toolbarBackground(themeStore.palette.background, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .overlay(alignment: .top) {
            if let song = player.downloadSongs.values.first,
               let fraction = player.downloadProgress[song.id] {
                HStack(spacing: 8) {
                    if fraction >= 0 {
                        SodaProgressBar(fraction: fraction).frame(width: 70)
                        Text("下载中 \(Int(min(max(fraction, 0), 1) * 100))% · \(song.name)")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("下载中… · \(song.name)")
                    }
                }
                .font(.caption.weight(.medium)).lineLimit(1)
                .frame(maxWidth: .infinity).padding(.horizontal, 16)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 6)
            }
        }
        .modifier(MiniPlayerAccessory(showPlayer: $showPlayer))
        .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .emphasis), value: player.current != nil)
        .sheet(isPresented: $showOnboarding) { OnboardingView().sodaBottomSheet(.large) }
        .alert("播放失败", isPresented: Binding(get: { player.error != nil && !showPlayer }, set: { if !$0 { player.error = nil } })) {
            Button("一键换线") { player.switchSource() }
            Button("好", role: .cancel) { player.error = nil }
        } message: { Text(player.error ?? "") }
        .onAppear {
            // First launch only: an existing library means this is
            // not a new user, never interrupt with the guide.
            if !onboardingDone {
                if library.liked.isEmpty, library.playlists.isEmpty,
                   library.recent.isEmpty, library.downloads.isEmpty {
                    showOnboarding = true
                } else {
                    onboardingDone = true
                }
            }
            // No backup-reminder popup on launch: it fired every
            // launch until an export happened and "稍后" recorded
            // nothing, so it could never be dismissed. The backup
            // entry and its due hint stay in 我的.
            if UserDefaults.standard.bool(forKey: "soda.weeklyReport") {
                library.scheduleWeeklyReport()
            }
        }
    }

    // Offline covers the page instead of replacing it, so search
    // text, results and scroll state survive a connectivity flip.
    @ViewBuilder
    private func offlineAware<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            content()
                .opacity(offline ? 0 : 1)
                .allowsHitTesting(!offline)
                .accessibilityHidden(offline)
            if offline { OfflineView() }
        }
    }

    // iOS 26: system tab bar capsule that minimizes on scroll down,
    // with the mini player riding as the bottom accessory — inline
    // beside the minimized bar, expanded above it otherwise. Search
    // stays inside the one capsule (no detached search circle).
    @ViewBuilder
    private var tabInterface: some View {
        if #available(iOS 26.0, *) {
            TabView(selection: $selectedTab) {
                Tab("漫游", systemImage: "dot.radiowaves.left.and.right", value: 0) { offlineAware { CodaRecommendView() }.adaptiveContent() }
                Tab("搜索", systemImage: "magnifyingglass", value: 1) { offlineAware { SearchView() }.adaptiveContent() }
                Tab("资料库", systemImage: "music.note.list", value: 2) { LibraryView().adaptiveContent() }
                Tab("我的", systemImage: "person.crop.circle", value: 3) { SettingsView().adaptiveContent() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            TabView(selection: $selectedTab) {
                offlineAware { CodaRecommendView() }.adaptiveContent().tabItem { Label("漫游", systemImage: "dot.radiowaves.left.and.right") }.tag(0)
                offlineAware { SearchView() }.adaptiveContent().tabItem { Label("搜索", systemImage: "magnifyingglass") }.tag(1)
                LibraryView().adaptiveContent().tabItem { Label("资料库", systemImage: "music.note.list") }.tag(2)
                SettingsView().adaptiveContent().tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(3)
            }
        }
    }
}


// Cover loader with browser headers + cache: platform CDNs reject bare AsyncImage requests.
final class CoverCache {
    static let shared = CoverCache()
    /// Memory ceiling for decoded covers. The cost charged per
    /// image is its true pixel footprint, so the ceiling holds
    /// on retina artwork instead of being under-counted by the
    /// point size; disk copies are untouched.
    static let memoryCountLimit = 100
    static let memoryByteLimit = 40 * 1024 * 1024
    static func cost(pixelWidth: CGFloat, pixelHeight: CGFloat) -> Int {
        guard pixelWidth > 0, pixelHeight > 0 else { return 1 }
        return max(Int(pixelWidth * pixelHeight * 4), 1)
    }
    private let cache = NSCache<NSString, UIImage>()
    /// Loads already running, by cache key: a list of rows
    /// sharing one cover (an album's tracks, a playlist) used
    /// to fetch, decode and write that cover once per row.
    private var inFlight: [String: (UUID, Task<UIImage?, Never>)] = [:]
    private let inFlightLock = NSLock()
    init() {
        cache.countLimit = Self.memoryCountLimit
        cache.totalCostLimit = Self.memoryByteLimit
    }
    func clearMemory() { cache.removeAllObjects() }
    private func store(_ image: UIImage, for key: NSString) {
        let cost = Self.cost(pixelWidth: image.size.width * image.scale,
                             pixelHeight: image.size.height * image.scale)
        cache.setObject(image, forKey: key, cost: cost)
    }
    private static func downsampled(_ image: UIImage) -> UIImage {
        // Cap at 1200px: the player cover is ~350pt (1050px on a
        // 3x screen), so the old 800 cap visibly softened it.
        let side = max(image.size.width, image.size.height)
        guard side > 1200, side > 0 else { return image }
        let scale = 1200 / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
    /// Memory only: disk read + decode here ran on the main
    /// thread from every row and now-playing write.
    func peek(_ raw: String?, large: Bool = false) -> UIImage? {
        if let raw, raw.hasPrefix("/") {
            return cache.object(forKey: raw as NSString)
        }
        guard let url = Self.normalized(raw, large: large) else { return nil }
        return cache.object(forKey: url.absoluteString as NSString)
    }
    func image(for raw: String?, large: Bool = false) async -> UIImage? {
        // Embedded local covers live as files in the sandbox.
        if let raw, raw.hasPrefix("/") {
            if let hit = cache.object(forKey: raw as NSString) { return hit }
            // Stored absolute paths die with the old container;
            // the file itself lives on under Documents/local-covers.
            let docs = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask)[0]
            let fallback = docs.appendingPathComponent("local-covers")
                .appendingPathComponent((raw as NSString).lastPathComponent).path
            let path = FileManager.default.fileExists(atPath: raw) ? raw : fallback
            let loaded = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: path).map(Self.downsampled)
            }.value
            if let loaded { store(loaded, for: raw as NSString) }
            return loaded
        }
        guard let url = Self.normalized(raw, large: large) else { return nil }
        if let hit = await fetch(url) { return hit }
        // The HD size rewrite is a guess per CDN; if that size does
        // not exist the original URL still serves the cover.
        if let plain = Self.normalized(raw, large: large, upgrade: false), plain != url,
           let hit = await fetch(plain) { return hit }
        // Last resort: the pre-HD sizes every CDN is known to serve.
        if let down = Self.downgraded(url), down != url {
            return await fetch(down)
        }
        return nil
    }
    private static func downgraded(_ url: URL) -> URL? {
        var text = url.absoluteString
        func swap(_ pattern: String, _ replacement: String) {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: .regularExpression)
        }
        swap("param=[0-9]+y[0-9]+", "param=400y400")
        swap("R[0-9]+x[0-9]+", "R300x300")
        swap("(stdmusic/)[0-9]+(/)", "${1}300${2}")
        swap("(albumcover/)[0-9]+(/)", "${1}300${2}")
        return URL(string: text)
    }
    private func fetch(_ url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit }
        inFlightLock.lock()
        if let running = inFlight[key as String] {
            inFlightLock.unlock()
            return await running.1.value
        }
        let token = UUID()
        let task = Task { await self.load(url, key: key) }
        inFlight[key as String] = (token, task)
        inFlightLock.unlock()
        let image = await task.value
        inFlightLock.lock()
        if inFlight[key as String]?.0 == token {
            inFlight.removeValue(forKey: key as String)
        }
        inFlightLock.unlock()
        return image
    }

    private func load(_ url: URL, key: NSString) async -> UIImage? {
        // Disk read, decode and downsample off the main thread:
        // scrolling rows used to decode 500px covers inline.
        let diskHit = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let disk = Self.diskURL(for: key as String)
            guard let data = try? Data(contentsOf: disk),
                  data.count <= 8 * 1024 * 1024,
                  let img = UIImage(data: data) else { return nil }
            return Self.downsampled(img)
        }.value
        if let diskHit { store(diskHit, for: key); return diskHit }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        if let host = url.host {
            if host.contains("126.net") { req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("gtimg.cn") { req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("kugou") { req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer") }
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              data.count <= 8 * 1024 * 1024,
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
        else { return nil }
        let small = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let img = UIImage(data: data) else { return nil }
            try? data.write(to: Self.diskURL(for: key as String), options: .atomic)
            return Self.downsampled(img)
        }.value
        guard let small else { return nil }
        store(small, for: key)
        return small
    }
    static func diskURL(for key: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return dir.appendingPathComponent("\(hash).img")
    }
    /// Cover URLs arrive small (NetEase was pinned to 400px, QQ
    /// and Kugou to 300px) while the player/hero artwork renders
    /// at ~1050px, so every big cover looked blurred. Rewrite to
    /// the CDN's HD size: list rows 500px, big artwork 1200px
    /// (QQ tops out at 800px; verified live, 1000px 404s). Old
    /// stored 300px URLs upgrade here too, and the new URL is a
    /// new cache key, so no stale blurry file is ever reused.
    static func normalized(_ raw: String?, large: Bool = false, upgrade: Bool = true) -> URL? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("//") { text = "https:" + text }
        if text.hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        text = text.replacingOccurrences(of: " ", with: "%20")
        guard upgrade else { return URL(string: text) }
        func swap(_ pattern: String, _ replacement: String) {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: .regularExpression)
        }
        if text.contains("126.net") {
            let size = large ? "1200y1200" : "500y500"
            if text.contains("param=") { swap("param=[0-9]+y[0-9]+", "param=" + size) }
            else { text += (text.contains("?") ? "&" : "?") + "param=" + size }
        } else if text.contains("gtimg.cn") {
            swap("R[0-9]+x[0-9]+", large ? "R800x800" : "R500x500")
        } else if text.contains("kugou") {
            let size = large ? "800" : "400"
            text = text.replacingOccurrences(of: "{size}", with: size)
            swap("(stdmusic/)[0-9]+(/)", "${1}" + size + "${2}")
        } else if text.contains("kuwo") {
            swap("(albumcover/)[0-9]+(/)", large ? "${1}800${2}" : "${1}500${2}")
        } else if text.contains("mzstatic.com") {
            // Apple Music artwork: .../300x300bb.jpg -> 1200 for big art.
            swap("[0-9]+x[0-9]+bb", large ? "1200x1200bb" : "500x500bb")
        } else if text.contains("douyinpic.com") || text.contains("byteimg.com") {
            // Qishui/Douyin CDN resize params arrive at list size.
            let size = large ? "1080" : "500"
            swap("resize:[0-9]+:[0-9]+", "resize:" + size + ":" + size)
            swap("c5_[0-9]+x[0-9]+", "c5_" + size + "x" + size)
        }
        return URL(string: text)
    }
}

struct CoverImage: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let cover: String?
    var large = false
    @State private var image: UIImage?
    init(cover: String?, large: Bool = false) {
        self.cover = cover
        self.large = large
        // Seed from memory so cached covers paint on first frame
        // instead of flashing the placeholder and re-rendering.
        _image = State(initialValue: CoverCache.shared.peek(cover, large: large) ?? (large ? CoverCache.shared.peek(cover) : nil))
    }
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [sodaLight.opacity(0.35), sodaDeep.opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .task(id: (cover ?? "") + (large ? "#hd" : "")) {
            // A changed cover must not keep showing the previous
            // song while loading, and a slow stale load must not
            // land over the new one.
            if let seeded = CoverCache.shared.peek(cover, large: large)
                ?? (large ? CoverCache.shared.peek(cover) : nil) {
                image = seeded
            } else if image != nil {
                image = nil
            }
            let loaded = await CoverCache.shared.image(for: cover, large: large)
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct MiniPlayerAccessory: ViewModifier {
    @EnvironmentObject var player: Player
    @Binding var showPlayer: Bool
    @Namespace private var playerTransition
    // 播放页退出照 Coda（用户 2026-12-23 再次提出右滑做成
    // Coda 一样）：Coda 用的是系统 zoom 转场——迷你播放器是
    // matchedTransitionSource、播放页 navigationTransition
    // (.zoom)，拖动（包括右滑）时系统让整页跟手缩小、缩回
    // 迷你播放器。以前 Soda 手写右滑位移，跟手和回弹都差一截，
    // build175 改成和 Coda 同一套；iOS 18 以下没有 zoom，
    // 继续走 PlayerView 里的手写右滑。
    // Reference behaviour: attach the accessory only while a track is
    // loaded. Leaving tabViewBottomAccessory on with empty content still
    // renders an empty translucent platter above the tab bar when idle,
    // so the whole modifier switches off instead. The modifier keeps
    // the TabView identity stable across the toggle.
    @ViewBuilder
    func body(content: Content) -> some View {
        Group {
            if player.current != nil {
                if #available(iOS 26.0, *) {
                    content.tabViewBottomAccessory {
                        InlineAwareMiniPlayer { showPlayer = true }
                            .modifier(PlayerZoomSource(namespace: playerTransition))
                    }
                } else {
                    content.safeAreaInset(edge: .bottom) {
                        MiniPlayer { showPlayer = true }
                            .modifier(PlayerZoomSource(namespace: playerTransition))
                            .padding(.bottom, 52)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } else {
                content
            }
        }
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView(systemZoomExit: PlayerZoomTransition.isAvailable)
                .modifier(PlayerPresentationBackground())
                .modifier(PlayerZoomTransition(namespace: playerTransition))
        }
    }
}

/// Coda 同款 zoom 转场（iOS 18+）：迷你播放器标记为转场源，
/// 播放页以 zoom 呈现，系统接管拖动退出（右滑/下滑/捏合），
/// 整页跟手缩回迷你播放器，不再靠手写位移模拟。
private enum PlayerZoomID {
    static let surface = "soda.player.surface"
}

private struct PlayerZoomSource: ViewModifier {
    let namespace: Namespace.ID
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: PlayerZoomID.surface,
                                            in: namespace)
        } else {
            content
        }
    }
}

private struct PlayerZoomTransition: ViewModifier {
    let namespace: Namespace.ID
    static var isAvailable: Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.navigationTransition(
                .zoom(sourceID: PlayerZoomID.surface, in: namespace))
        } else {
            content
        }
    }
}

/// 播放页右滑退出时露出底下的页面，cover 背景必须透明。
struct PlayerPresentationBackground: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(.clear)
        } else {
            content
        }
    }
}

@available(iOS 26.0, *)
private struct InlineAwareMiniPlayer: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var lastKnownInline: Bool?
    let open: () -> Void
    var body: some View {
        MiniPlayer(open: open, inline: placement.map { $0 == .inline } ?? lastKnownInline ?? false)
            .onChange(of: placement.map { $0 == .inline }, initial: true) { _, isInline in
                if let isInline { lastKnownInline = isInline }
            }
    }
}

struct CoverView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let song: Song; var size: CGFloat = 48
    var body: some View {
        SodaArtwork(cover: song.cover, size: size)
    }
}

struct SongRow: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let song: Song; let list: [Song]
    var index: Int? = nil // album style: track number instead of artwork
    /// Set only on recommendation surfaces (discovery / mood /
    /// roam): tapping the row is accepting that recommendation,
    /// recorded once in the event stream. Plain lists leave it
    /// nil so library plays never inflate the profile.
    var recommendationSource: String? = nil
    @State private var message: String?
    // One sheet slot for the whole row: three separate sheet
    // modifiers on every row made long lists carry hundreds of
    // presentation registrations.
    private enum RowSheet: Identifiable {
        case comments, artist(ArtistHit), album(AlbumHit)
        var id: String {
            switch self {
            case .comments: return "comments"
            case .artist(let hit): return "artist-\(hit.id)"
            case .album(let hit): return "album-\(hit.id)"
            }
        }
    }
    @State private var rowSheet: RowSheet?
    private func playRow() {
        if let recommendationSource {
            SodaEventStore.shared.record(.recommendationAccepted,
                                         song: song,
                                         source: recommendationSource)
        }
        player.play(song, in: list)
    }
    var body: some View {
        HStack(spacing: 12) {
            if let index {
                Group {
                    if player.current?.id == song.id {
                        Image(systemName: "waveform").foregroundStyle(sodaColor)
                    } else {
                        Text("\(index)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(.body).frame(width: 28)
            } else {
                SodaArtwork(cover: song.cover, size: SodaLayout.trackArtwork,
                            isPlaying: player.current?.id == song.id && player.isPlaying)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).font(.body.weight(.medium)).tracking(-0.2).lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(player.current?.id == song.id ? sodaAccentText : .primary)
                Text(song.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                if let fraction = player.downloadProgress[song.id] {
                    HStack(spacing: 6) {
                        if fraction >= 0 {
                            SodaProgressBar(fraction: fraction, height: 3).frame(width: 90)
                            Text("下载中 \(Int(min(max(fraction, 0), 1) * 100))%")
                                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        } else {
                            ProgressView().controlSize(.small)
                            Text("下载中…")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if player.current?.id == song.id, index == nil {
                Image(systemName: "waveform").font(.caption.weight(.semibold)).foregroundStyle(sodaColor)
            } else {
                Text(song.durationText).font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            SodaIconButton(icon: library.isLiked(song) ? "heart.fill" : "heart",
                           label: library.isLiked(song) ? "取消喜欢 \(song.name)" : "喜欢 \(song.name)",
                           isActive: library.isLiked(song)) {
                library.toggleLike(song)
            }
        }
        .frame(minHeight: SodaLayout.rowHeight)
        .padding(.horizontal, 10)
        .background {
            if player.current?.id == song.id {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [sodaColor.opacity(0.11), sodaColor.opacity(0.04)],
                                         startPoint: .leading, endPoint: .trailing))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(sodaColor.opacity(0.18), lineWidth: 0.5))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { playRow() }
        // A tap gesture alone is invisible to VoiceOver: give
        // the row button semantics and an explicit action. The
        // like button inside stays its own element.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(song.name)，\(song.artist)")
        .accessibilityValue(player.current?.id == song.id
                            ? (player.isPlaying ? "正在播放" : "已暂停") : "")
        .accessibilityHint("点按播放")
        .accessibilityAction { playRow() }
        .contextMenu {
            Button { player.playNext(song); message = "已设为下一首播放" } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { library.toggleLike(song) } label: { Label(library.isLiked(song) ? "取消喜欢" : "我喜欢", systemImage: "heart") }
            ForEach(library.playlists) { playlist in
                Button { library.addToPlaylist(playlist.id, song: song) } label: {
                    Label("加入「\(playlist.name)」", systemImage: "plus")
                }
            }
            Button {
                Task {
                    let name = song.artist.components(separatedBy: CharacterSet(charactersIn: "/、&")).first ?? song.artist
                    if let hit = await SearchService.searchArtists(name.trimmingCharacters(in: .whitespaces)).first {
                        rowSheet = .artist(hit)
                    } else { message = "没找到歌手页" }
                }
            } label: { Label("看歌手", systemImage: "person") }
            if !song.album.isEmpty {
                Button {
                    Task {
                        if let hit = await SearchService.searchAlbums(song.album).first {
                            rowSheet = .album(hit)
                        } else { message = "没找到专辑页" }
                    }
                } label: { Label("看专辑", systemImage: "square.stack") }
            }
            Button { player.switchSource(song, in: list) } label: {
                Label("换条线路播", systemImage: "arrow.triangle.2.circlepath")
            }
            Button { rowSheet = .comments } label: { Label("评论", systemImage: "text.bubble") }
            if song.localFile == nil {
                Button {
                    Task {
                        do { library.addDownload(try await player.download(song)); message = "已下载" }
                        catch { message = "下载失败：\(error.localizedDescription)" }
                    }
                } label: { Label("下载", systemImage: "arrow.down.circle") }
            }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
        .sheet(item: $rowSheet) { sheet in
            switch sheet {
            case .comments: CommentsView(song: song).sodaBottomSheet(.medium)
            case .artist(let hit): NavigationStack { ArtistView(artist: hit) }.sodaBottomSheet(.large)
            case .album(let hit): NavigationStack { AlbumView(album: hit) }.sodaBottomSheet(.large)
            }
        }
    }
}

