import SwiftUI
import Network
import AVFoundation

/// Car mode: big cover, live lyric line, progress, transport,
/// like / shuffle / repeat / queue / volume — all oversized
/// targets so a glance and one tap is enough while driving.
/// Every size scales with the screen so the whole page fits
/// one screen on any iPhone, portrait or landscape.
private struct CarMetrics {
    let unit: CGFloat
    let cover: CGFloat
    let landscape: Bool
    init(size: CGSize) {
        landscape = size.width > size.height
        if landscape {
            unit = min(max(min(size.height / 430, size.width / 920), 0.62), 1.0)
            cover = min(250 * unit, size.height * 0.52, size.width * 0.34)
        } else {
            unit = min(max(min(size.height / 860, size.width / 380), 0.62), 1.08)
            cover = min(215 * unit, size.width * 0.62, size.height * 0.27)
        }
    }
    func s(_ value: CGFloat) -> CGFloat { value * unit }
    func font(_ value: CGFloat, min minimum: CGFloat = 12) -> CGFloat {
        max(minimum, value * unit)
    }
}

struct CarModeView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @State private var showQueue = false
    var body: some View {
        GeometryReader { geo in
            let m = CarMetrics(size: geo.size)
            ZStack {
                ThemeBackdrop().ignoresSafeArea()
                if player.current != nil {
                    LinearGradient(colors: [.black.opacity(0.20), .black.opacity(0.35), .black.opacity(0.65)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea()
                }
                VStack(spacing: m.s(12)) {
                    topBar(m)
                    if let song = player.current {
                        if m.landscape {
                            HStack(alignment: .center, spacing: m.s(28)) {
                                VStack(spacing: m.s(12)) {
                                    cover(song, m)
                                    titles(song, m)
                                }
                                .frame(maxWidth: .infinity)
                                VStack(spacing: m.s(12)) {
                                    CarLyricLine(clock: player.clock, m: m)
                                    CarProgress(clock: player.clock, m: m)
                                    transport(m)
                                    toggles(song, m)
                                    volume(m)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .frame(maxHeight: .infinity)
                        } else {
                            cover(song, m)
                            titles(song, m)
                            CarLyricLine(clock: player.clock, m: m)
                            CarProgress(clock: player.clock, m: m)
                            transport(m)
                            toggles(song, m)
                            volume(m)
                            Spacer(minLength: 0)
                        }
                    } else {
                        Spacer()
                        Image(systemName: "car.fill")
                            .font(.system(size: m.s(64))).foregroundStyle(.white.opacity(0.4))
                        Text("还没播放").font(.system(size: m.font(30), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                        Text("先选一首歌，再进车载模式")
                            .font(.system(size: m.font(20))).foregroundStyle(.white.opacity(0.5))
                        Spacer()
                    }
                }
                .padding(.horizontal, max(16, m.s(24)))
                .padding(.top, m.s(8))
                .padding(.bottom, m.s(12))
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showQueue) { carQueue.sodaBottomSheet(.medium) }
    }
    private func topBar(_ m: CarMetrics) -> some View {
        HStack {
            Label("车载模式", systemImage: "car.fill")
                .font(.system(size: m.font(16), weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, m.s(16)).padding(.vertical, m.s(10))
                .background(Capsule().fill(.white.opacity(0.12)))
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: m.font(20), weight: .bold)).foregroundStyle(.white.opacity(0.9))
                    .frame(width: max(44, m.s(52)), height: max(44, m.s(52)))
                    .background(Circle().fill(.white.opacity(0.12)))
                    .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 1))
                    .contentShape(Circle())
            }
            .accessibilityLabel("退出车载模式")
        }
    }
    private func cover(_ song: Song, _ m: CarMetrics) -> some View {
        CoverImage(cover: song.cover, large: true)
            .frame(width: m.cover, height: m.cover)
            .clipShape(RoundedRectangle(cornerRadius: m.s(28), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: m.s(28), style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: m.s(28), y: m.s(14))
    }
    private func titles(_ song: Song, _ m: CarMetrics) -> some View {
        VStack(spacing: m.s(6)) {
            Text(song.name).font(.system(size: m.font(30), weight: .bold))
                .foregroundStyle(.white).lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(song.artist).font(.system(size: m.font(19), weight: .medium))
                .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
    private func transport(_ m: CarMetrics) -> some View {
        HStack(spacing: m.s(28)) {
            carButton("backward.fill", label: "上一首", m: m) { player.previous() }
            Button { player.toggle() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().tint(.black).scaleEffect(1.6 * m.unit)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: m.s(60))).foregroundStyle(.black)
                    }
                }
                .frame(width: m.s(112), height: m.s(112))
                .background(Circle().fill(.white))
                .shadow(color: .black.opacity(0.4), radius: m.s(18), y: m.s(8))
                .contentShape(Circle())
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            carButton("forward.fill", label: "下一首", m: m) { player.next() }
        }
    }
    private func toggles(_ song: Song, _ m: CarMetrics) -> some View {
        HStack(spacing: m.s(14)) {
            carToggle("shuffle", label: "随机", active: player.shuffle, m: m) {
                player.shuffle.toggle()
                if player.shuffle { player.repeatOne = false }
            }
            carToggle(library.isLiked(song) ? "heart.fill" : "heart",
                      label: "我喜欢", active: library.isLiked(song),
                      tint: .pink, m: m) { library.toggleLike(song) }
            carToggle("repeat.1", label: "单曲循环", active: player.repeatOne, m: m) {
                player.repeatOne.toggle()
                if player.repeatOne { player.shuffle = false }
            }
            carToggle("list.bullet", label: "队列", active: false, m: m) {
                showQueue = true
            }
        }
    }
    private func volume(_ m: CarMetrics) -> some View {
        HStack(spacing: m.s(14)) {
            Image(systemName: "speaker.fill")
                .font(.system(size: m.font(20))).foregroundStyle(.white.opacity(0.7))
            SystemVolumeSlider(trackHeight: max(6, m.s(8)))
                .frame(height: max(44, m.s(56)))
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: m.font(20))).foregroundStyle(.white.opacity(0.7))
        }
        .frame(minHeight: max(44, m.s(56)))
        .padding(.horizontal, m.s(20))
        .background(Capsule().fill(.white.opacity(0.10)))
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
    }
    private var carQueue: some View {
        NavigationStack {
            List(player.queue) { song in
                Button { player.play(song, in: player.queue) } label: {
                    HStack(spacing: 14) {
                        CoverImage(cover: song.cover)
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.name)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(player.current?.id == song.id ? sodaColor : .primary)
                                .lineLimit(1)
                            Text(song.artist).font(.system(size: 16))
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if player.current?.id == song.id {
                            Image(systemName: "waveform").foregroundStyle(sodaColor)
                        }
                    }
                    .frame(minHeight: 72).contentShape(Rectangle())
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showQueue = false }
                }
            }
        }
    }
    private func carButton(_ icon: String, label: String, m: CarMetrics,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: m.s(36))).foregroundStyle(.white)
                .frame(width: m.s(88), height: m.s(88))
                .background(Circle().fill(.white.opacity(0.14)))
                .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 1))
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
    }
    private func carToggle(_ icon: String, label: String, active: Bool,
                           tint: Color = .white, m: CarMetrics,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: m.s(4)) {
                Image(systemName: icon).font(.system(size: m.font(28), weight: .semibold))
                Text(label).font(.system(size: m.font(15), weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(active ? tint : .white.opacity(0.75))
            .frame(maxWidth: .infinity, minHeight: max(52, m.s(72)))
            .background(RoundedRectangle(cornerRadius: m.s(20), style: .continuous)
                .fill(active ? tint.opacity(0.24) : .white.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: m.s(20), style: .continuous)
                .stroke(active ? tint.opacity(0.35) : .white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(active ? "已开启" : "")
    }
}

/// Current + next lyric line, large enough to read at a glance.
private struct CarLyricLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    let m: CarMetrics
    var body: some View {
        let lines = player.lyrics.lines
        let i = clock.activeLyricIndex
        VStack(spacing: m.s(4)) {
            Text(current(lines, i))
                .font(.system(size: m.font(24), weight: .bold))
                .foregroundStyle(.white).lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .frame(minHeight: m.s(60))
            Text(next(lines, i))
                .font(.system(size: m.font(18)))
                .foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: m.s(24))
        }
        .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .standard), value: i)
    }
    private func current(_ lines: [SodaLyricLine], _ i: Int?) -> String {
        guard let i, lines.indices.contains(i) else {
            return player.lyricsLoading ? "歌词加载中…" : " "
        }
        return lines[i].text
    }
    private func next(_ lines: [SodaLyricLine], _ i: Int?) -> String {
        guard let i, lines.indices.contains(i + 1) else { return " " }
        return lines[i + 1].text
    }
}

/// Seek bar with elapsed / remaining, thick target for driving.
private struct CarProgress: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    let m: CarMetrics
    @State private var scrubbing: Double?
    var body: some View {
        let catalog = Double(player.current?.durationMS ?? 0) / 1000
        let duration = max(catalog > 0 ? catalog : clock.duration, 1)
        let value = scrubbing ?? min(clock.position, duration)
        VStack(spacing: m.s(2)) {
            Slider(value: Binding(get: { value },
                                  set: { scrubbing = $0 }),
                   in: 0...duration) { editing in
                if !editing, let target = scrubbing {
                    player.seek(target); scrubbing = nil
                }
            }
            .tint(.white)
            .frame(minHeight: max(40, m.s(48)))
            HStack {
                Text(Self.time(value)).monospacedDigit()
                Spacer()
                Text("-\(Self.time(max(duration - value, 0)))").monospacedDigit()
            }
            .font(.system(size: m.font(17), weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
        }
    }
    private static func time(_ s: Double) -> String {
        let v = max(Int(s), 0)
        return String(format: "%d:%02d", v / 60, v % 60)
    }
}

/// Lyric poster: pick a line, render a shareable card with the
/// cover, song and artist.
struct LyricPosterView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    @State private var selected: String = ""
    @State private var cover: UIImage?
    @State private var rendered: UIImage?
    private var lines: [String] {
        var seen = Set<String>()
        return player.lyrics.lines.map { $0.text.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { geo in
                    let width = SodaLayout.posterWidth(forContainerWidth: geo.size.width)
                    poster
                        .scaleEffect(width / 300)
                        .frame(width: width, height: width * 4 / 3)
                        .frame(maxWidth: .infinity)
                }
                .frame(height: 400)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(radius: 16, y: 6)
                if lines.isEmpty {
                    Text("这首歌还没有歌词").foregroundStyle(.secondary)
                } else {
                    List(lines, id: \.self) { line in
                        Button { selected = line } label: {
                            HStack {
                                Text(line).foregroundStyle(.primary).lineLimit(2)
                                Spacer()
                                if selected == line {
                                    Image(systemName: "checkmark").foregroundStyle(sodaColor)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
                if let rendered {
                    ShareLink(item: Image(uiImage: rendered),
                              preview: SharePreview("歌词海报", image: Image(uiImage: rendered))) {
                        Label("分享海报", systemImage: "square.and.arrow.up")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent).tint(sodaColor)
                    .padding(.horizontal)
                }
            }
            .padding(.top, 12)
            .navigationTitle("歌词海报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if selected.isEmpty {
                    if let i = player.activeLyricIndex, player.lyrics.lines.indices.contains(i) {
                        selected = player.lyrics.lines[i].text
                    } else { selected = lines.first ?? "" }
                }
                cover = await CoverCache.shared.image(for: player.current?.cover, large: true)
                render()
            }
            .onChange(of: selected) { _ in render() }
        }
    }
    private var poster: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.35, blue: 0.42),
                                    Color(red: 0.02, green: 0.10, blue: 0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill()
                    .frame(width: 300, height: 400).clipped().blur(radius: 30)
                    .overlay(Color.black.opacity(0.45))
            }
            VStack(spacing: 18) {
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                        .frame(width: 120, height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text(selected.isEmpty ? "选一句歌词" : selected)
                    .font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).lineLimit(4)
                    .padding(.horizontal, 24)
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Text(player.current?.name ?? "").font(.headline).foregroundStyle(.white)
                        .lineLimit(1)
                    Text(player.current?.artist ?? "").font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Text("Soda").font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5)).padding(.top, 6)
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 28)
            .frame(width: 300, height: 400)
        }
        .frame(width: 300, height: 400)
    }
    @MainActor private func render() {
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        rendered = renderer.uiImage
    }
}

/// Connectivity watch for offline mode: no network means the app
/// shows downloads only and stays quiet instead of erroring.
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()
    @Published var isOffline = false
    private let monitor = NWPathMonitor()
    init() {
        // Seed from the current path so a cold offline launch
        // does not flash the online pages first.
        isOffline = monitor.currentPath.status != .satisfied
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let offline = path.status != .satisfied
                if self.isOffline != offline { self.isOffline = offline }
            }
        }
        monitor.start(queue: DispatchQueue(label: "soda.network"))
    }
}

struct OfflineView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var library: Library
    var body: some View {
        NavigationStack {
            Group {
                if library.downloads.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.slash").font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("离线模式").font(.headline)
                        Text("还没有已下载的歌曲，联网后下载就能离线听。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                } else {
                    List {
                        Section {
                            Label("离线模式，只显示已下载", systemImage: "wifi.slash")
                                .foregroundStyle(.secondary)
                        }
                        .listRowBackground(Color.clear)
                        Section("已下载") {
                            // Records whose file is gone cannot play
                            // offline; listing them is a dead end.
                            let playable = library.downloads.filter(\.hasLocalFile)
                            ForEach(playable) { song in
                                SongRow(song: song, list: playable)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .themeBackground()
            .navigationTitle("离线")
        }
    }
}

/// Ringtone trim ranges: a clip is 5-40 seconds (the system
/// ringtone ceiling), always inside the song.
enum RingtoneTrim {
    static let lengthRange: ClosedRange<Double> = 5...40
    static func clamped(start: Double, length: Double,
                        duration: Double) -> (start: Double, length: Double) {
        let safeDuration = duration.isFinite ? max(duration, 0) : 0
        let safeLength = min(
            max(length.isFinite ? length : lengthRange.lowerBound,
                lengthRange.lowerBound),
            min(lengthRange.upperBound, max(safeDuration, lengthRange.lowerBound)))
        let maxStart = max(safeDuration - safeLength, 0)
        let safeStart = min(max(start.isFinite ? start : 0, 0), maxStart)
        return (safeStart, safeLength)
    }
}

/// Trim a ringtone from the song's local file, preview the clip,
/// and export it as an .m4r into Documents/铃声 (visible in the
/// Files app) with a share sheet. iOS gives no app a way to set
/// the system ringtone directly, so the sheet says plainly that
/// the file goes through GarageBand or a computer.
struct RingtoneView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @State private var sourceURL: URL?
    @State private var duration: Double = 0
    @State private var start: Double = 0
    @State private var length: Double = 30
    @State private var isLoading = true
    @State private var isDownloading = false
    @State private var isExporting = false
    @State private var exportedURL: URL?
    @State private var failureMessage: String?
    @State private var previewPlayer: AVAudioPlayer?
    @State private var previewTask: Task<Void, Never>?
    @State private var previewing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let song = player.current {
                        HStack(spacing: 12) {
                            CoverImage(cover: song.cover, large: false)
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).lineLimit(1)
                                Text(song.artist).font(.subheadline)
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                .themeCardRow()

                if isLoading {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在找这首歌的本地文件…")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .themeCardRow()
                } else if sourceURL == nil {
                    Section {
                        Label("这首歌还没有下载到本地，先下载再截取铃声。",
                              systemImage: "arrow.down.circle")
                        Button {
                            Task { await downloadSource() }
                        } label: {
                            if isDownloading {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("正在下载…")
                                }
                            } else {
                                Label("下载这首歌", systemImage: "arrow.down.circle.fill")
                            }
                        }
                        .disabled(isDownloading || player.current == nil)
                        if let failureMessage {
                            Label(failureMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                    .themeCardRow()
                } else {
                    Section {
                        trimSlider(title: "开始", value: $start,
                                   range: 0...max(duration - length, 0.1),
                                   label: Self.timeText(start))
                        trimSlider(title: "长度", value: $length,
                                   range: RingtoneTrim.lengthRange,
                                   label: "\(Int(length.rounded())) 秒")
                        HStack(spacing: 12) {
                            Button { preview() } label: {
                                Label(previewing ? "停止试听" : "试听",
                                      systemImage: previewing ? "stop.fill" : "play.fill")
                            }
                            Spacer()
                            Text("\(Self.timeText(start)) – \(Self.timeText(start + length))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .tint(Color.primary)
                    } header: {
                        Text("截取范围")
                    } footer: {
                        Text("铃声最长 40 秒。导出后存到文件 App 的「铃声」文件夹；iOS 不能直接设置铃声，需要用 GarageBand 或电脑把文件导入为铃声。")
                    }
                    .themeCardRow()

                    Section {
                        if let exportedURL {
                            ShareLink(item: exportedURL) {
                                Label("分享铃声文件", systemImage: "square.and.arrow.up")
                            }
                            .tint(Color.primary)
                            Text("已保存：文件 App → 铃声 → \(exportedURL.lastPathComponent)")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button {
                                Task { await export() }
                            } label: {
                                if isExporting {
                                    HStack(spacing: 8) {
                                        ProgressView().controlSize(.small)
                                        Text("正在导出…")
                                    }
                                } else {
                                    Label("导出铃声", systemImage: "bell.fill")
                                }
                            }
                            .tint(Color.primary)
                            .disabled(isExporting)
                        }
                        if let failureMessage {
                            Label(failureMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                    .themeCardRow()
                }
            }
            .scrollContentBackground(.hidden)
            .themeBackground()
            .navigationTitle("截取铃声")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.tint(Color.primary)
                }
            }
            .task { await loadSource() }
            .onDisappear { stopPreview() }
            .onChange(of: length) { _ in exportedURL = nil; clampRange() }
            .onChange(of: start) { _ in exportedURL = nil; clampRange() }
        }
    }

    private func trimSlider(title: String, value: Binding<Double>,
                            range: ClosedRange<Double>, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(label).font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range).tint(sodaMuted)
        }
        .padding(.vertical, 4)
    }

    private static func timeText(_ s: Double) -> String {
        let v = max(Int(s.rounded()), 0)
        return String(format: "%d:%02d", v / 60, v % 60)
    }

    private func clampRange() {
        let clamped = RingtoneTrim.clamped(start: start, length: length, duration: duration)
        if clamped.start != start { start = clamped.start }
        if clamped.length != length { length = clamped.length }
    }

    private func localSource() -> URL? {
        guard let song = player.current else { return nil }
        if song.hasLocalFile { return song.localFileURL }
        if let saved = library.downloads.first(where: { $0.id == song.id }),
           saved.hasLocalFile {
            return saved.localFileURL
        }
        return nil
    }

    private func loadSource() async {
        defer { isLoading = false }
        sourceURL = localSource()
        await loadDuration()
    }

    private func loadDuration() async {
        guard let sourceURL else { return }
        let asset = AVURLAsset(url: sourceURL)
        if let loaded = try? await asset.load(.duration),
           loaded.seconds.isFinite, loaded.seconds > 0 {
            duration = loaded.seconds
        } else {
            duration = max(player.duration, 0)
        }
        start = duration > 90 ? 45 : 0
        clampRange()
    }

    private func downloadSource() async {
        guard let song = player.current, !isDownloading else { return }
        isDownloading = true
        failureMessage = nil
        defer { isDownloading = false }
        do {
            let saved = try await player.download(song)
            library.addDownload(saved)
            sourceURL = saved.hasLocalFile ? saved.localFileURL : localSource()
            if sourceURL == nil {
                failureMessage = "下载完成但没找到本地文件，再试一次。"
            } else {
                await loadDuration()
            }
        } catch {
            failureMessage = "下载失败：\(error.localizedDescription)"
        }
    }

    private func preview() {
        if previewing { stopPreview(); return }
        guard let sourceURL else { return }
        do {
            let audio = try AVAudioPlayer(contentsOf: sourceURL)
            audio.currentTime = start
            audio.prepareToPlay()
            audio.play()
            previewPlayer = audio
            previewing = true
            let clip = length
            previewTask?.cancel()
            previewTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(clip))
                guard !Task.isCancelled else { return }
                stopPreview()
            }
        } catch {
            failureMessage = "试听失败：\(error.localizedDescription)"
        }
    }

    private func stopPreview() {
        previewTask?.cancel(); previewTask = nil
        previewPlayer?.stop(); previewPlayer = nil
        previewing = false
    }

    private func export() async {
        guard let sourceURL, let song = player.current, !isExporting else { return }
        isExporting = true
        failureMessage = nil
        defer { isExporting = false }
        stopPreview()

        let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = documents.appendingPathComponent("铃声", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            let existing = Set(
                (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            let safe = song.name
                .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            var name = "\(safe.isEmpty ? "铃声" : safe).m4r"
            if existing.contains(name) {
                var n = 2
                while existing.contains("\(safe) \(n).m4r") { n += 1 }
                name = "\(safe) \(n).m4r"
            }
            let destination = folder.appendingPathComponent(name)

            let asset = AVURLAsset(url: sourceURL)
            guard let session = AVAssetExportSession(
                asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                failureMessage = "这个文件格式无法导出为铃声"
                return
            }
            session.outputURL = destination
            session.outputFileType = .m4a
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                duration: CMTime(seconds: length, preferredTimescale: 600))
            await withCheckedContinuation { continuation in
                session.exportAsynchronously { continuation.resume() }
            }
            if session.status == .completed {
                exportedURL = destination
            } else {
                try? FileManager.default.removeItem(at: destination)
                failureMessage = "导出失败：\(session.error?.localizedDescription ?? "未知错误")"
            }
        } catch {
            failureMessage = "导出失败：\(error.localizedDescription)"
        }
    }
}
